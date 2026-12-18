import { env } from 'cloudflare:test';
import { exports } from 'cloudflare:workers';
import { beforeEach, describe, expect, it } from 'vitest';
import { collectGold, readGold } from '../src/gold';
import { sha256Base64Url } from '../src/crypto';

const start = Date.parse('2026-12-13T17:00:00Z') / 1000;
const bar = 'SJL1L10', ring = 'SJ9999';
const ask = (code: string, token = '') => new Request('https://amc.test/v1/gold?product=' + code,
  { headers: { Authorization: 'Bearer ' + token } });
const quote = { buy: 132000000, sell: 136000000, currency: 'VND' };
function feed(now: number, change = {}, other = {}) {
  return async (url: string) => {
    const code = new URL(url).searchParams.get('type');
    if (!code) return Response.json({ success: true, timestamp: now, prices: {
      [bar]: { ...quote, ...change }, [ring]: { ...quote, buy: 131800000, ...other },
    } });
    return Response.json({ success: true, type: code, history: [
      { date: '2026-12-14', prices: { [code]: { buy: 1, sell: 2 } } },
      { date: '2026-12-13', prices: { [code]: { buy: 130000000, sell: 135000000 } } },
      { date: '2026-12-12', prices: { [code]: { buy: 131000000, sell: 135500000 } } },
      { date: '2026-12-11', prices: { [code]: { buy: null, sell: 1 } } },
    ] });
  };
}
async function read(code: string, now = start + 1000) {
  return (await readGold(ask(code), env, now)).json<any>();
}

describe('gold price collection', () => {
  beforeEach(async () => {
    await env.DB.batch(['gold_samples', 'gold_daily', 'gold_sync'].map(t => env.DB.prepare('DELETE FROM ' + t)));
  });

  it('stores a shared snapshot, deduplicates buckets and imports only closed dates', async () => {
    await collectGold(env, start, feed(start));
    const calls: string[] = [];
    await collectGold(env, start + 3, async url => {
      calls.push(url);
      return feed(start + 3, { buy: 132100000 })(url);
    });
    expect(calls).toEqual(['https://www.vang.today/api/prices']);
    const result = await read(bar);
    expect(result.latest.buy).toBe(132100000);
    expect(result.intraday).toHaveLength(1);
    expect(result.daily.map((d: any) => d.date)).toEqual(['2026-12-12','2026-12-13','2026-12-14']);
    expect(result.daily.at(-1)).toMatchObject({ buy: 132100000, origin: 'observed' });
    expect((await read(ring)).latest.buy).toBe(131800000);
  });

  it('rejects bad currency, reversed spreads and older bulletins per product', async () => {
    await collectGold(env, start, feed(start));
    await collectGold(env, start + 300, feed(start + 300, { currency: 'USD' }));
    await collectGold(env, start + 600, feed(start + 600, { buy: 999999999 }, { sell: 0 }));
    await collectGold(env, start + 900, feed(start - 1, { buy: 1 }));
    expect((await read(bar)).checkedAt).toBe(start);
    expect((await read(bar)).latest.buy).toBe(quote.buy);
    expect((await read(ring)).intraday).toHaveLength(2);
  });

  it('rolls over at Vietnam midnight and keeps the previous close until reconciliation', async () => {
    await collectGold(env, start - 300, feed(start - 300));
    expect((await read(bar, start)).intraday).toEqual([]);
    await collectGold(env, start, feed(start));
    expect((await read(bar)).daily.at(-2).origin).toBe('observed');
    await collectGold(env, start + 300, feed(start + 300));
    expect((await read(bar)).daily.at(-2)).toMatchObject({ origin: 'history', buy: 130000000 });
    expect((await read(bar)).intraday).toHaveLength(2);
    await collectGold(env, start + 50 * 86400, feed(start + 50 * 86400));
    const old = await env.DB.prepare('SELECT count(*) n FROM gold_samples WHERE bucket < ?').bind((start + 86400) / 300).first('n');
    expect(old).toBe(0);
  });

  it('honors upstream retry-after, then recovers without erasing prices', async () => {
    await collectGold(env, start, feed(start));
    let calls = 0;
    const retry = async () => {
      calls++;
      return new Response(null, { status: 429, headers: { 'Retry-After': '600' } });
    };
    await collectGold(env, start + 300, retry);
    await collectGold(env, start + 600, retry);
    expect(calls).toBe(1);
    expect((await read(bar)).sourceAt).toBe(start);
    await collectGold(env, start + 900, feed(start + 900));
    expect((await read(bar)).sourceAt).toBe(start + 900);
  });

  it('requires a real AMC session, limits product codes and returns a retryable empty state', async () => {
    expect((await exports.default.fetch(ask(bar))).status).toBe(401);
    const token = crypto.randomUUID(), id = crypto.randomUUID(), now = new Date().toISOString();
    await env.DB.batch([
      env.DB.prepare('INSERT INTO users(id,email,password_salt,password_hash,created_at,updated_at) VALUES(?,?,?,?,?,?)')
        .bind(id,id+'@test.invalid','s','h',now,now),
      env.DB.prepare('INSERT INTO sessions(token_hash,user_id,created_at,expires_at) VALUES(?,?,?,?)')
        .bind(await sha256Base64Url(token),id,now,new Date(Date.now()+86400000).toISOString()),
    ]);
    expect((await exports.default.fetch(ask('XAUUSD', token))).status).toBe(400);
    expect((await exports.default.fetch(ask(bar, token))).status).toBe(503);
    await collectGold(env, start, feed(start));
    const response = await exports.default.fetch(ask(bar, token));
    expect(response.status).toBe(200);
    expect(await response.json()).toMatchObject({ source: 'vang.today', product: bar, unit: 'VND/luong' });
  });

  it('requests and retains up to 365 days of daily history for the year chart', async () => {
    const requestedUrls: string[] = [];
    const fullYearHistory = (code: string) =>
      Array.from({ length: 365 }, (_, i) => {
        const d = new Date((start + 7 * 3600 - (i + 1) * 86400) * 1000).toISOString().slice(0, 10);
        return { date: d, prices: { [code]: { buy: 120000000 + i * 10000, sell: 124000000 + i * 10000 } } };
      });
    await collectGold(env, start, async (url) => {
      requestedUrls.push(url);
      const code = new URL(url).searchParams.get('type');
      if (!code) {
        return Response.json({
          success: true,
          timestamp: start,
          prices: { [bar]: quote, [ring]: { ...quote, buy: 131800000 } },
        });
      }
      return Response.json({ success: true, type: code, history: fullYearHistory(code) });
    });
    expect(requestedUrls).toContain(`https://www.vang.today/api/prices?type=${bar}&days=365`);
    expect(requestedUrls).toContain(`https://www.vang.today/api/prices?type=${ring}&days=365`);
    const result = await read(bar, start + 1000);
    expect(result.daily).toHaveLength(365);
    expect(result.daily[0].origin).toBe('history');
    expect(result.daily.at(-1).origin).toBe('observed');
  });
});
