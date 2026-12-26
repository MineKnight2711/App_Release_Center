import { env } from 'cloudflare:test';
import { exports } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { featureSql } from '../src/report';

async function call(method: string, path: string, token: string, body?: unknown) {
  const response = await exports.default.fetch(new Request(`https://amc-api.test/v1/analytics/${path}`, {
    method, headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
    body: body === undefined ? undefined : JSON.stringify(body),
  }));
  return { status: response.status, body: await response.json() as any };
}
async function principal(role = 'admin') {
  const uid = crypto.randomUUID(), team = crypto.randomUUID(), token = `amc_${crypto.randomUUID()}`;
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(token));
  const hash = btoa(String.fromCharCode(...new Uint8Array(digest))).replaceAll('+', '-').replaceAll('/', '_').replace(/=+$/, '');
  const now = new Date().toISOString();
  await env.DB.batch([
    env.DB.prepare('INSERT INTO users(id,email,password_salt,password_hash,created_at,updated_at,active_team_id) VALUES (?,?,?,?,?,?,?)').bind(uid, `${uid}@test.invalid`, 's', 'h', now, now, team),
    env.DB.prepare('INSERT INTO teams(id,name,created_by_uid,created_at,updated_at) VALUES (?,?,?,?,?)').bind(team, 'Analytics test', uid, now, now),
    env.DB.prepare('INSERT INTO team_members(team_id,user_id,role,joined_at,updated_at) VALUES (?,?,?,?,?)').bind(team, uid, role, now, now),
    env.DB.prepare('INSERT INTO sessions(token_hash,user_id,created_at,expires_at) VALUES (?,?,?,?)').bind(hash, uid, now, new Date(Date.now() + 86400000).toISOString()),
  ]);
  return { uid, team, token };
}
function event(team: string, overrides: Record<string, unknown> = {}) {
  return { schema_version: 1, event_id: crypto.randomUUID(), team_id: team,
    feature_id: 'bundle.check', event_name: 'action.started', operation_id: crypto.randomUUID(),
    occurred_at: new Date(Date.now() - 1000).toISOString(), platform: 'windows', build_id: 'pilot', source: 'file_picker', ...overrides };
}
const ingest = (p: Awaited<ReturnType<typeof principal>>, events: unknown[]) => call('POST', 'events', p.token, { expected_user_id: p.uid, events });


it('compares D1 statement costs on the same local database', async () => {
  const actor = await principal();
  const started = Array.from({length: 40}, () => event(actor.team));
  const outcomes = started.slice(0,35).map((s,i)=>event(actor.team,{operation_id:s.operation_id,event_name:'action.completed',duration_ms:10,result_category:'passed'}));
  const extra = Array.from({length: 20},()=>event(actor.team,{event_name:'feature.opened',operation_id:undefined}));
  const data = await ingest(actor,[...started,...outcomes,...extra]);
  expect(data.body.ack.filter((v:any)=>v.status==='accepted')).toHaveLength(95);
  const bindings = [new Date(Date.now()-86400000).toISOString(), new Date().toISOString(),actor.team,null];
  const rows = await env.DB.prepare(`WITH selected AS (
      SELECT * FROM analytics_events WHERE occurred_at>=?1 AND occurred_at<=?2 AND (?3 IS NULL OR team_id=?3) AND (?4 IS NULL OR platform=?4)
    ), per_user AS (
      SELECT feature_id,subject_id,COUNT(DISTINCT day) AS active_days FROM selected WHERE event_name='action.started' GROUP BY feature_id,subject_id
    ) SELECT feature_id,
      COUNT(DISTINCT CASE WHEN event_name IN ('feature.eligible_day','action.started') THEN subject_id END) AS eligible_users,
      COUNT(DISTINCT CASE WHEN event_name='action.started' THEN subject_id END) AS users,
      SUM(event_name='feature.opened') AS opens, SUM(event_name='action.started') AS uses,
      SUM(event_name='action.started' AND EXISTS(SELECT 1 FROM analytics_events e WHERE e.subject_id=selected.subject_id AND e.operation_id=selected.operation_id AND e.event_name='action.completed' AND e.result_category!='verification_required' AND e.occurred_at<=?2)) AS completed,
      SUM(event_name='action.started' AND EXISTS(SELECT 1 FROM analytics_events e WHERE e.subject_id=selected.subject_id AND e.operation_id=selected.operation_id AND e.event_name='action.failed' AND e.occurred_at<=?2)) AS failed,
      SUM(event_name='action.started' AND EXISTS(SELECT 1 FROM analytics_events e WHERE e.subject_id=selected.subject_id AND e.operation_id=selected.operation_id AND e.event_name='action.cancelled' AND e.occurred_at<=?2)) AS cancelled,
      (SELECT COUNT(*) FROM per_user u WHERE u.feature_id=selected.feature_id AND active_days>=2) AS returning_users,
      MAX(received_at) AS last_received_at
      FROM selected GROUP BY feature_id`).bind(...bindings).all<Record<string, unknown>>();
  // Match outcomes across the window boundary; never infer failures from missing events.
  const pending = await env.DB.prepare(`SELECT s.feature_id,COUNT(*) AS unresolved FROM analytics_events s
    WHERE s.event_name='action.started' AND s.occurred_at>=?1 AND s.occurred_at<=?2 AND (?3 IS NULL OR s.team_id=?3) AND (?4 IS NULL OR s.platform=?4)
    AND NOT EXISTS(SELECT 1 FROM analytics_events e WHERE e.subject_id=s.subject_id AND e.operation_id=s.operation_id AND e.phase='terminal' AND (e.result_category IS NULL OR e.result_category!='verification_required') AND e.occurred_at<=?2)
    GROUP BY s.feature_id`).bind(...bindings).all<{ feature_id: string; unresolved: number }>();

  const current = await env.DB.prepare(featureSql(actor.team)).bind(...bindings).all<Record<string,unknown>>();
  const expected=rows.results.map(r=>({...r,unresolved:pending.results.find(p=>p.feature_id===r.feature_id)?.unresolved??0}));
  expect(current.results).toEqual(expected);
  console.log('D1 reads',rows.meta.rows_read, pending.meta.rows_read, current.meta.rows_read);
  expect(current.meta.rows_read).toBeLessThan(rows.meta.rows_read+pending.meta.rows_read);
});
