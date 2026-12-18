import { env } from 'cloudflare:test';
import { exports } from 'cloudflare:workers';
import { beforeEach, describe, expect, it } from 'vitest';
import { sha256Base64Url } from '../src/crypto';
import { collectFuel, readFuel } from '../src/fuel';

// 2026-12-16 09:00:00 UTC+7 (Wednesday)
const start = Date.parse('2026-12-16T02:00:00Z') / 1000;
const ron95 = 'RON95_III';
const e5 = 'E5_RON92';
const ron95v = 'RON95_V';
const diesel = 'DO_005S';

const ask = (code: string, token = '') =>
  new Request('https://amc.test/v1/fuel?product=' + code, {
    headers: { Authorization: 'Bearer ' + token },
  });

function pvRows(date: string, updatedAt: string, override: Record<string, Record<string, unknown>> = {}) {
  return [
    {
      title: 'Xăng E10 RON 95 Mức 3',
      date: `${date} 00:00:00`,
      updated_at: updatedAt,
      zone1_price: 18730,
      zone2_price: 19100,
      daily_change: 0,
      adjustment_change: 150,
      zone2_adjustment_change: 150,
      ...override[ron95],
    },
    {
      title: 'Xăng E5 RON 92 Mức 2',
      date: `${date} 00:00:00`,
      updated_at: updatedAt,
      zone1_price: 17920,
      zone2_price: 18270,
      daily_change: 0,
      adjustment_change: 80,
      zone2_adjustment_change: 80,
      ...override[e5],
    },
    {
      title: 'Xăng E10 RON 95 Mức 5',
      date: `${date} 00:00:00`,
      updated_at: updatedAt,
      zone1_price: 21030,
      zone2_price: 21450,
      daily_change: 0,
      adjustment_change: 150,
      zone2_adjustment_change: 160,
      ...override[ron95v],
    },
    {
      title: 'DO 0,05S Mức 2',
      date: `${date} 00:00:00`,
      updated_at: updatedAt,
      zone1_price: 23800,
      zone2_price: 24270,
      daily_change: 0,
      adjustment_change: -980,
      zone2_adjustment_change: -1000,
      ...override[diesel],
    },
  ];
}

function feed(now: number, options: { emptyToday?: boolean; override?: Record<string, Record<string, unknown>>; historyDays?: number } = {}) {
  const updatedAt = new Date((now - 120) * 1000).toISOString();
  const count = options.historyDays ?? 5;
  return async (url: string) => {
    if (url.includes('/api/pvdate/')) {
      const date = url.split('/api/pvdate/')[1];
      if (options.emptyToday && date === '2026-12-16') {
        return Response.json([[], [], [], []]);
      }
      return Response.json([
        pvRows(date, updatedAt, options.override),
        [],
        pvRows('2026-12-15', '2026-12-14T17:00:04.000000Z'),
        [],
      ]);
    }
    const rows = Array.from({ length: count }, (_, idx) => {
      const d = new Date((now + 7 * 3600 - (count - idx) * 86400) * 1000).toISOString().slice(0, 10);
      const wave = (idx % 10) * 0.02;
      return {
        date: d,
        e: Number((18.6 + wave).toFixed(2)),
        b: Number((17.8 + wave).toFixed(2)),
        g: Number((20.9 + wave).toFixed(2)),
        c: Number((23.7 + wave).toFixed(2)),
      };
    });
    return Response.json(rows);
  };
}

async function read(code: string, now = start + 60) {
  return (await readFuel(ask(code), env, now)).json<any>();
}

describe('fuel price collection', () => {
  beforeEach(async () => {
    await env.DB.batch(['fuel_samples', 'fuel_daily', 'fuel_sync'].map((t) => env.DB.prepare('DELETE FROM ' + t)));
  });

  it('collects latest Petrolimex zones, adjustment deltas and 1-year history', async () => {
    await collectFuel(env, start, feed(start, { historyDays: 364 }));
    const res = await read(ron95);
    expect(res).toMatchObject({
      product: ron95,
      source: 'giaxanghomnay.com',
      unit: 'VND/lit',
      latest: { zone1: 18730, zone2: 19100, adjustmentChange: 150, zone2AdjustmentChange: 150 },
    });
    expect(res.intraday).toHaveLength(1);
    expect(res.daily).toHaveLength(365);
    expect(res.daily.at(-1)).toMatchObject({ date: '2026-12-16', zone1: 18730, zone2: 19100, origin: 'observed' });
    // Yesterday's zone2 from pvdate section 2 is preserved even when history runs.
    expect(res.daily.at(-2).zone2).toBe(19100);
    const syncRow = await env.DB.prepare("SELECT next_at FROM fuel_sync WHERE task='history365'").first<{ next_at: number }>();
    expect(syncRow?.next_at).toBeGreaterThan(start + 3600);
    expect((await read(e5)).latest.zone1).toBe(17920);
    expect((await read(ron95v)).latest.zone1).toBe(21030);
    expect((await read(diesel)).latest.adjustmentChange).toBe(-980);
  });

  it('falls back to yesterday pvdate right after Vietnam midnight when today is empty', async () => {
    const calls: string[] = [];
    await collectFuel(env, start, async (url) => {
      calls.push(url);
      return feed(start, { emptyToday: true })(url);
    });
    expect(calls).toContain('https://giaxanghomnay.com/api/pvdate/2026-12-16');
    expect(calls).toContain('https://giaxanghomnay.com/api/pvdate/2026-12-15');
    const res = await read(ron95);
    expect(res.latest.zone1).toBe(18730);
  });

  it('rejects reversed zone prices and respects 429 retry-after', async () => {
    await collectFuel(
      env,
      start,
      feed(start, {
        override: { [ron95]: { zone1_price: 20000, zone2_price: 19000 } },
      }),
    );
    await expect(readFuel(ask(ron95), env, start + 60)).rejects.toThrow();
    expect((await read(e5)).latest.zone1).toBe(17920);

    let hits = 0;
    const retry = async () => {
      hits++;
      return new Response(null, { status: 429, headers: { 'Retry-After': '600' } });
    };
    await collectFuel(env, start + 900, retry);
    await collectFuel(env, start + 1200, retry);
    expect(hits).toBe(1);
    await collectFuel(env, start + 1800, feed(start + 1800));
    expect((await read(ron95, start + 1860)).latest.zone1).toBe(18730);
  });

  it('enforces AMC session auth, validates product codes and returns retryable 503 when empty', async () => {
    expect((await exports.default.fetch(ask(ron95))).status).toBe(401);
    const token = crypto.randomUUID(),
      id = crypto.randomUUID(),
      now = new Date().toISOString();
    await env.DB.batch([
      env.DB
        .prepare('INSERT INTO users(id,email,password_salt,password_hash,created_at,updated_at) VALUES(?,?,?,?,?,?)')
        .bind(id, id + '@test.invalid', 's', 'h', now, now),
      env.DB
        .prepare('INSERT INTO sessions(token_hash,user_id,created_at,expires_at) VALUES(?,?,?,?)')
        .bind(await sha256Base64Url(token), id, now, new Date(Date.now() + 86400000).toISOString()),
    ]);
    expect((await exports.default.fetch(ask('AVGAS', token))).status).toBe(400);
    expect((await exports.default.fetch(ask(ron95, token))).status).toBe(503);
    await collectFuel(env, start, feed(start));
    const response = await exports.default.fetch(ask(ron95, token));
    expect(response.status).toBe(200);
    expect(await response.json()).toMatchObject({ source: 'giaxanghomnay.com', product: ron95, unit: 'VND/lit' });
  });
});
