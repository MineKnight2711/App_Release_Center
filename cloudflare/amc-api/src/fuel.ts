import { ApiError, json } from './http';

const source = 'giaxanghomnay.com';
const pvDateBase = 'https://giaxanghomnay.com/api/pvdate/';
const chartEndpoint = 'https://giaxanghomnay.com/api/chart?range=1y';
const products = ['RON95_III', 'E5_RON92', 'RON95_V', 'DO_005S'] as const;
type FuelCode = (typeof products)[number];

const day = 86400;
const offset = 7 * 3600;
const historyDays = 365;
const retentionDays = 380;
const batchSize = 50;
const marketDate = (time: number) => new Date((time + offset) * 1000).toISOString().slice(0, 10);
const midnight = (time: number) => Math.floor((time + offset) / day) * day - offset;
type Get = (url: string, init: RequestInit) => Promise<Response>;

type FuelQuote = {
  zone1: number;
  zone2: number;
  sourceAt: number;
  adjustmentChange: number | null;
  zone2AdjustmentChange: number | null;
};

type SampleRow = {
  zone1: number;
  zone2: number;
  adjustmentChange: number | null;
  zone2AdjustmentChange: number | null;
  checkedAt: number;
  sourceAt: number;
};

function object(value: unknown): Record<string, unknown> {
  return value && typeof value === 'object' && !Array.isArray(value) ? (value as Record<string, unknown>) : {};
}

async function batchChunked(db: D1Database, writes: D1PreparedStatement[]) {
  for (let index = 0; index < writes.length; index += batchSize) {
    await db.batch(writes.slice(index, index + batchSize));
  }
}

function defer(db: D1Database, task: string, time: number) {
  return db.prepare(`INSERT INTO fuel_sync (task, next_at) VALUES (?, ?)
    ON CONFLICT(task) DO UPDATE SET next_at = max(next_at, excluded.next_at)`).bind(task, time);
}

function normalizeTitle(raw: string): string {
  return raw
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .toLowerCase()
    .replace(/đ/g, 'd')
    .replace(/\s+/g, ' ')
    .trim();
}

function matchFuelProduct(title: unknown): { code: FuelCode; priority: number } | null {
  if (typeof title !== 'string') return null;
  const text = normalizeTitle(title);
  if (text.includes('ron 95') && (text.includes('muc 3') || text.includes('95-iii') || text.includes('95 iii'))) {
    // Prefer E10 RON 95-III over legacy RON 95-III if both appear in the same table.
    return { code: 'RON95_III', priority: text.includes('e10') ? 2 : 1 };
  }
  if (text.includes('e5') && text.includes('ron 92')) {
    return { code: 'E5_RON92', priority: 2 };
  }
  if (text.includes('ron 95') && (text.includes('muc 5') || text.includes('95-v') || text.includes('95 v'))) {
    return { code: 'RON95_V', priority: text.includes('e10') ? 2 : 1 };
  }
  if (text.includes('0,05s') || text.includes('0.05s')) {
    return { code: 'DO_005S', priority: 2 };
  }
  return null;
}

function parseVnd(value: unknown): number | null {
  if (typeof value !== 'number' || !Number.isSafeInteger(value) || value < 1000 || value > 200000) return null;
  return value;
}

function parseDelta(value: unknown): number | null {
  if (typeof value !== 'number' || !Number.isSafeInteger(value) || Math.abs(value) > 50000) return null;
  return value;
}

function parseTimestamp(value: unknown, fallback: number, now: number): number {
  if (typeof value === 'string') {
    const parsed = Date.parse(value);
    if (Number.isFinite(parsed)) {
      const seconds = Math.floor(parsed / 1000);
      if (seconds > 0 && seconds <= now + 60) return seconds;
    }
  }
  return fallback;
}

function parseChartPrice(row: Record<string, unknown>, code: FuelCode): number | null {
  const keys =
    code === 'RON95_III'
      ? ['e', 'a']
      : code === 'E5_RON92'
        ? ['b']
        : code === 'RON95_V'
          ? ['g']
          : ['c'];
  for (const key of keys) {
    const raw = row[key];
    if (typeof raw === 'number' && Number.isFinite(raw) && raw > 1 && raw < 200) {
      return Math.round(raw * 1000);
    }
  }
  return null;
}

function extractPvSection(rows: unknown, now: number): Map<FuelCode, FuelQuote> {
  const found = new Map<FuelCode, { priority: number; quote: FuelQuote }>();
  if (!Array.isArray(rows)) return new Map();
  for (const item of rows) {
    const row = object(item);
    const match = matchFuelProduct(row.title);
    if (!match) continue;
    const zone1 = parseVnd(row.zone1_price);
    const zone2 = parseVnd(row.zone2_price);
    if (zone1 == null || zone2 == null || zone2 < zone1) continue;
    const existing = found.get(match.code);
    if (existing && existing.priority > match.priority) continue;
    found.set(match.code, {
      priority: match.priority,
      quote: {
        zone1,
        zone2,
        sourceAt: parseTimestamp(row.updated_at, now, now),
        adjustmentChange: parseDelta(row.adjustment_change),
        zone2AdjustmentChange: parseDelta(row.zone2_adjustment_change),
      },
    });
  }
  return new Map([...found.entries()].map(([code, entry]) => [code, entry.quote]));
}

function latestPollDelay(now: number): number {
  // Vietnam Liên Bộ fuel adjustments normally take effect Thursday at 15:00 UTC+7.
  const local = new Date((now + offset) * 1000);
  const thursday = local.getUTCDay() === 4;
  const minutes = local.getUTCHours() * 60 + local.getUTCMinutes();
  return thursday && minutes >= 14 * 60 + 40 && minutes <= 15 * 60 + 40 ? 300 : 900;
}

async function storeLatest(db: D1Database, payload: unknown, dateLabel: string, now: number) {
  if (!Array.isArray(payload) || payload.length === 0) throw new Error('Invalid fuel pvdate payload');
  const todayQuotes = extractPvSection(payload[0], now);
  if (todayQuotes.size === 0) throw new Error('No valid fuel quotes');
  const yesterdayQuotes = payload.length >= 3 ? extractPvSection(payload[2], now) : new Map<FuelCode, FuelQuote>();
  const yesterdayLabel = marketDate(Date.parse(`${dateLabel}T00:00:00Z`) / 1000 - day);
  const bucket = Math.floor(now / 300);
  const writes: D1PreparedStatement[] = [];

  for (const [code, quote] of todayQuotes.entries()) {
    writes.push(
      db
        .prepare(
          `INSERT INTO fuel_samples
            (source, product, bucket, checked_at, source_at, zone1, zone2, adjustment_change, zone2_adjustment_change)
          SELECT ?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9
          WHERE NOT EXISTS (SELECT 1 FROM
            (SELECT checked_at FROM fuel_samples WHERE source = ?1 AND product = ?2
             ORDER BY bucket DESC LIMIT 1) WHERE checked_at > ?4)
          ON CONFLICT(source, product, bucket) DO UPDATE SET
            checked_at=excluded.checked_at, source_at=excluded.source_at,
            zone1=excluded.zone1, zone2=excluded.zone2,
            adjustment_change=excluded.adjustment_change,
            zone2_adjustment_change=excluded.zone2_adjustment_change`,
        )
        .bind(
          source,
          code,
          bucket,
          now,
          quote.sourceAt,
          quote.zone1,
          quote.zone2,
          quote.adjustmentChange,
          quote.zone2AdjustmentChange,
        ),
    );
    writes.push(
      db
        .prepare(
          `INSERT INTO fuel_daily (source, product, day, zone1, zone2, origin)
          VALUES (?, ?, ?, ?, ?, 'observed')
          ON CONFLICT(source, product, day) DO UPDATE SET
            zone1=excluded.zone1, zone2=excluded.zone2, origin='observed'`,
        )
        .bind(source, code, dateLabel, quote.zone1, quote.zone2),
    );
  }

  for (const [code, quote] of yesterdayQuotes.entries()) {
    writes.push(
      db
        .prepare(
          `INSERT INTO fuel_daily (source, product, day, zone1, zone2, origin)
          VALUES (?, ?, ?, ?, ?, 'observed')
          ON CONFLICT(source, product, day) DO UPDATE SET
            zone1=excluded.zone1, zone2=excluded.zone2
          WHERE zone2 IS NULL OR origin='observed'`,
        )
        .bind(source, code, yesterdayLabel, quote.zone1, quote.zone2),
    );
  }

  writes.push(defer(db, 'latest', now + latestPollDelay(now)));
  await batchChunked(db, writes);
}

async function storeHistory(db: D1Database, payload: unknown, now: number) {
  if (!Array.isArray(payload)) throw new Error('Invalid fuel history');
  const today = marketDate(now);
  const earliest = marketDate(now - (historyDays - 1) * day);
  const writes: D1PreparedStatement[] = [];

  for (const item of payload) {
    const row = object(item);
    const date = row.date;
    if (
      typeof date !== 'string' ||
      date >= today ||
      date < earliest ||
      !/^\d{4}-\d{2}-\d{2}$/.test(date) ||
      !Number.isFinite(Date.parse(date)) ||
      new Date(date).toISOString().slice(0, 10) !== date
    ) {
      continue;
    }
    for (const code of products) {
      const zone1 = parseChartPrice(row, code);
      if (zone1 == null) continue;
      writes.push(
        db
          .prepare(
            `INSERT INTO fuel_daily (source, product, day, zone1, zone2, origin)
            VALUES (?, ?, ?, ?, NULL, 'history')
            ON CONFLICT(source, product, day) DO UPDATE SET
              zone1=excluded.zone1,
              zone2=CASE WHEN fuel_daily.zone2 >= excluded.zone1 THEN fuel_daily.zone2 ELSE NULL END,
              origin='history'
            WHERE origin != 'history' OR zone1 != excluded.zone1`,
          )
          .bind(source, code, date, zone1),
      );
    }
  }
  if (!writes.length) throw new Error('No valid fuel history');
  writes.push(defer(db, 'history365', midnight(now) + day + 300));
  await batchChunked(db, writes);
}

async function handleRateLimit(db: D1Database, response: Response, now: number) {
  const header = response.headers.get('Retry-After') ?? '';
  const until = /^\d+$/.test(header) ? now + Number(header) : Math.ceil(Date.parse(header) / 1000);
  await defer(db, 'provider', Number.isSafeInteger(until) ? Math.max(now + 300, until) : now + 900).run();
}

// The read route never contacts the provider. Only the shared schedule fetches data.
export async function collectFuel(env: Env, now = Math.floor(Date.now() / 1000), get: Get = fetch) {
  const db = env.DB;
  const state = await db.prepare('SELECT task, next_at FROM fuel_sync').all<{ task: string; next_at: number }>();
  const next = new Map(state.results.map((row) => [row.task, row.next_at]));
  if (now < (next.get('provider') ?? 0)) return;

  if (now >= (next.get('latest') ?? 0)) {
    const today = marketDate(now);
    const yesterday = marketDate(now - day);
    let stored = false;
    for (const dateLabel of [today, yesterday]) {
      try {
        const response = await get(`${pvDateBase}${dateLabel}`, {
          headers: { Accept: 'application/json' },
          redirect: 'manual',
          signal: AbortSignal.timeout(8000),
        });
        if (response.status === 429) {
          await handleRateLimit(db, response, now);
          return;
        }
        if (!response.ok) throw new Error('Fuel pvdate HTTP ' + response.status);
        const payload = await response.json();
        if (Array.isArray(payload) && Array.isArray(payload[0]) && payload[0].length === 0) {
          // Right after midnight Vietnam time, today's row may not be published yet.
          continue;
        }
        await storeLatest(db, payload, dateLabel, now);
        stored = true;
        break;
      } catch (error) {
        console.warn('Fuel latest collection failed', dateLabel, error instanceof Error ? error.message : 'Unknown error');
      }
    }
    if (!stored) {
      await defer(db, 'latest', now + 300).run();
    }
  }

  if (now >= (next.get('history365') ?? 0)) {
    try {
      const response = await get(chartEndpoint, {
        headers: { Accept: 'application/json' },
        redirect: 'manual',
        signal: AbortSignal.timeout(10000),
      });
      if (response.status === 429) {
        await handleRateLimit(db, response, now);
        return;
      }
      if (!response.ok) throw new Error('Fuel history HTTP ' + response.status);
      const payload = await response.json();
      await storeHistory(db, payload, now);
    } catch (error) {
      console.warn('Fuel history collection failed', error instanceof Error ? error.message : 'Unknown error');
      await defer(db, 'history365', now + 3600).run();
    }
  }

  if (now >= (next.get('cleanup') ?? 0)) {
    const cleanup = products.flatMap((code) => [
      db
        .prepare(
          `DELETE FROM fuel_samples WHERE source=?1 AND product=?2 AND bucket < ?3
          AND bucket < (SELECT max(bucket) FROM fuel_samples WHERE source=?1 AND product=?2)`,
        )
        .bind(source, code, Math.floor((now - 3 * day) / 300)),
      db
        .prepare('DELETE FROM fuel_daily WHERE source=? AND product=? AND day < ?')
        .bind(source, code, marketDate(now - retentionDays * day)),
    ]);
    await db.batch([...cleanup, defer(db, 'cleanup', midnight(now) + day)]);
  }
}

export async function readFuel(request: Request, env: Env, now = Math.floor(Date.now() / 1000)) {
  const code = new URL(request.url).searchParams.get('product');
  if (!products.some((p) => p === code)) throw new ApiError(400, 'invalid-product', 'Invalid fuel product.');
  const start = midnight(now);
  const db = env.DB;
  const sampleCols =
    'zone1, zone2, adjustment_change AS adjustmentChange, zone2_adjustment_change AS zone2AdjustmentChange, checked_at AS checkedAt, source_at AS sourceAt';
  const [latest, samples, days] = await db.batch([
    db
      .prepare(`SELECT ${sampleCols} FROM fuel_samples WHERE source=? AND product=? ORDER BY bucket DESC LIMIT 1`)
      .bind(source, code),
    db
      .prepare(
        `SELECT zone1, zone2, checked_at AS checkedAt, source_at AS sourceAt FROM fuel_samples
        WHERE source=? AND product=? AND bucket>=? AND bucket<? ORDER BY bucket LIMIT 288`,
      )
      .bind(source, code, start / 300, (start + day) / 300),
    db
      .prepare(
        `SELECT day AS date, zone1, zone2, origin FROM fuel_daily WHERE source=? AND product=?
        AND day>=? AND day<=? ORDER BY day LIMIT ${historyDays}`,
      )
      .bind(source, code, marketDate(now - (historyDays - 1) * day), marketDate(now)),
  ]);
  const current = latest.results[0] as SampleRow | undefined;
  if (!current) throw new ApiError(503, 'fuel-unavailable', 'Chưa nhận được giá xăng.');
  const { zone1, zone2, adjustmentChange, zone2AdjustmentChange, checkedAt, sourceAt } = current;
  return json({
    product: code,
    source,
    unit: 'VND/lit',
    latest: {
      zone1,
      zone2,
      ...(adjustmentChange != null ? { adjustmentChange } : {}),
      ...(zone2AdjustmentChange != null ? { zone2AdjustmentChange } : {}),
    },
    sourceAt,
    checkedAt,
    intraday: samples.results,
    daily: days.results,
  });
}
