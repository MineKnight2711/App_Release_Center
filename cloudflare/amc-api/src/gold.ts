import { ApiError, json } from './http';

const source = 'vang.today';
const endpoint = 'https://www.vang.today/api/prices';
const products = ['SJL1L10', 'SJ9999'] as const;
const day = 86400;
const offset = 7 * 3600;
const historyDays = 365;
const retentionDays = 380;
const batchSize = 50;
const historyTask = (code: string) => `history365:${code}`;
const marketDate = (time: number) => new Date((time + offset) * 1000).toISOString().slice(0, 10);
const midnight = (time: number) => Math.floor((time + offset) / day) * day - offset;
type Price = { buy: number; sell: number };
type Sample = Price & { checkedAt: number; sourceAt: number };
type Get = (url: string, init: RequestInit) => Promise<Response>;

async function batchChunked(db: D1Database, writes: D1PreparedStatement[]) {
  for (let index = 0; index < writes.length; index += batchSize) {
    await db.batch(writes.slice(index, index + batchSize));
  }
}

function object(value: unknown): Record<string, unknown> {
  return value && typeof value === 'object' && !Array.isArray(value) ? value as Record<string, unknown> : {};
}

function price(value: unknown, requireCurrency: boolean): Price | null {
  const { buy, sell, currency } = object(value);
  if ((requireCurrency || currency != null) && currency !== 'VND') return null;
  if (typeof buy !== 'number' || !Number.isSafeInteger(buy) || buy <= 0 ||
      typeof sell !== 'number' || !Number.isSafeInteger(sell) || sell < buy) return null;
  return { buy, sell };
}

function defer(db: D1Database, task: string, time: number) {
  return db.prepare(`INSERT INTO gold_sync (task, next_at) VALUES (?, ?)
    ON CONFLICT(task) DO UPDATE SET next_at = max(next_at, excluded.next_at)`).bind(task, time);
}

async function storeLatest(db: D1Database, data: Record<string, unknown>, now: number) {
  const timestamp = data.timestamp;
  if (typeof timestamp !== 'number' || !Number.isSafeInteger(timestamp) ||
      timestamp <= 0 || timestamp > now + 60) throw new Error('Invalid gold timestamp');
  const prices = object(data.prices);
  const bucket = Math.floor(now / 300);
  const writes: D1PreparedStatement[] = [];
  for (const code of products) {
    const quote = price(prices[code], true);
    if (!quote) {
      console.warn('Missing or invalid gold price', code);
      continue;
    }
    // Never let an older upstream response or a delayed cron overwrite a newer quote.
    writes.push(db.prepare(`INSERT INTO gold_samples
        (source, product, bucket, checked_at, source_at, buy, sell)
      SELECT ?1, ?2, ?3, ?4, ?5, ?6, ?7
      WHERE NOT EXISTS (SELECT 1 FROM
        (SELECT source_at, checked_at FROM gold_samples WHERE source = ?1 AND product = ?2
         ORDER BY bucket DESC LIMIT 1) WHERE source_at > ?5 OR checked_at > ?4)
      ON CONFLICT(source, product, bucket) DO UPDATE SET
        checked_at=excluded.checked_at, source_at=excluded.source_at, buy=excluded.buy, sell=excluded.sell`)
      .bind(source, code, bucket, now, timestamp, quote.buy, quote.sell));
    if (marketDate(timestamp) === marketDate(now)) {
      writes.push(db.prepare(`INSERT INTO gold_daily (source, product, day, buy, sell, origin)
        SELECT source, product, ?, buy, sell, 'observed' FROM gold_samples
        WHERE source=? AND product=? AND bucket=? AND checked_at=? AND source_at=?
        ON CONFLICT(source, product, day) DO UPDATE SET buy=excluded.buy, sell=excluded.sell
        WHERE origin='observed'`).bind(marketDate(now), source, code, bucket, now, timestamp));
    }
  }
  if (writes.length) await db.batch(writes);
}

async function storeHistory(db: D1Database, code: string, data: Record<string, unknown>, now: number) {
  if (data.type !== code || !Array.isArray(data.history)) throw new Error('Invalid gold history');
  const today = marketDate(now), earliest = marketDate(now - (historyDays - 1) * day);
  const writes: D1PreparedStatement[] = [];
  for (const item of data.history.slice(0, historyDays)) {
    const row = object(item), date = row.date;
    if (typeof date !== 'string' || date >= today || date < earliest ||
      !/^\d{4}-\d{2}-\d{2}$/.test(date) || !Number.isFinite(Date.parse(date)) ||
      new Date(date).toISOString().slice(0, 10) !== date) continue;
    const quote = price(object(row.prices)[code], false);
    if (!quote) continue;
    writes.push(db.prepare(`INSERT INTO gold_daily (source, product, day, buy, sell, origin)
      VALUES (?, ?, ?, ?, ?, 'history')
      ON CONFLICT(source, product, day) DO UPDATE SET
        buy=excluded.buy, sell=excluded.sell, origin='history'
      WHERE origin != 'history' OR buy != excluded.buy OR sell != excluded.sell`)
      .bind(source, code, date, quote.buy, quote.sell));
  }
  if (!writes.length) throw new Error('No valid gold history');
  writes.push(defer(db, historyTask(code), midnight(now) + day + 300));
  await batchChunked(db, writes);
}

// The read route never contacts the provider. Only the shared schedule fetches data.
export async function collectGold(env: Env, now = Math.floor(Date.now() / 1000), get: Get = fetch) {
  const db = env.DB;
  const state = await db.prepare('SELECT task, next_at FROM gold_sync').all<{task: string; next_at: number}>();
  const next = new Map(state.results.map(row => [row.task, row.next_at]));
  if (now < (next.get('provider') ?? 0)) return;
  for (const task of ['latest', ...products]) {
    const syncKey = task === 'latest' ? 'latest' : historyTask(task);
    if (now < (next.get(syncKey) ?? 0)) continue;
    const url = task === 'latest' ? endpoint : `${endpoint}?type=${task}&days=${historyDays}`;
    try {
      const response = await get(url, {
        headers: { Accept: 'application/json' }, redirect: 'manual', signal: AbortSignal.timeout(8000),
      });
      if (response.status === 429) {
        const header = response.headers.get('Retry-After') ?? '';
        const until = /^\d+$/.test(header) ? now + Number(header) : Math.ceil(Date.parse(header) / 1000);
        await defer(db, 'provider', Number.isSafeInteger(until) ? Math.max(now + 300, until) : now + 900).run();
        return;
      }
      if (!response.ok) throw new Error('Gold HTTP ' + response.status);
      const data = object(await response.json());
      if (data.success !== true) throw new Error('Gold source unavailable');
      if (task === 'latest') await storeLatest(db, data, now);
      else await storeHistory(db, task, data, now);
    } catch (error) {
      console.warn('Gold collection failed', task, error instanceof Error ? error.message : 'Unknown error');
      // Space out historical retries independently of current quotes.
      if (task !== 'latest') await defer(db, syncKey, now + 3600).run();
    }
  }
  if (now >= (next.get('cleanup') ?? 0)) {
    const cleanup = products.flatMap(code => [
      db.prepare(`DELETE FROM gold_samples WHERE source=?1 AND product=?2 AND bucket < ?3
        AND bucket < (SELECT max(bucket) FROM gold_samples WHERE source=?1 AND product=?2)`)
        .bind(source, code, Math.floor((now - 3 * day) / 300)),
      db.prepare('DELETE FROM gold_daily WHERE source=? AND product=? AND day < ?')
        .bind(source, code, marketDate(now - retentionDays * day)),
    ]);
    await db.batch([...cleanup, defer(db, 'cleanup', midnight(now) + day)]);
  }
}

export async function readGold(request: Request, env: Env, now = Math.floor(Date.now() / 1000)) {
  const code = new URL(request.url).searchParams.get('product');
  if (!products.some(p => p === code)) throw new ApiError(400, 'invalid-product', 'Invalid gold product.');
  const start = midnight(now), db = env.DB;
  const columns = 'buy, sell, checked_at AS checkedAt, source_at AS sourceAt';
  const [latest, samples, days] = await db.batch([
    db.prepare(`SELECT ${columns} FROM gold_samples WHERE source=? AND product=? ORDER BY bucket DESC LIMIT 1`)
      .bind(source, code),
    db.prepare(`SELECT ${columns} FROM gold_samples WHERE source=? AND product=?
      AND bucket>=? AND bucket<? AND source_at>=? ORDER BY bucket LIMIT 288`)
      .bind(source, code, start / 300, (start + day) / 300, start),
    db.prepare(`SELECT day AS date, buy, sell, origin FROM gold_daily WHERE source=? AND product=?
      AND day>=? AND day<=? ORDER BY day LIMIT ${historyDays}`)
      .bind(source, code, marketDate(now - (historyDays - 1) * day), marketDate(now)),
  ]);
  const current = latest.results[0] as Sample | undefined;
  if (!current) throw new ApiError(503, 'gold-unavailable', 'Chưa nhận được giá vàng.');
  const { buy, sell, checkedAt, sourceAt } = current;
  return json({
    product: code, source, unit: 'VND/luong', latest: { buy, sell }, sourceAt, checkedAt,
    intraday: samples.results, daily: days.results,
  });
}
