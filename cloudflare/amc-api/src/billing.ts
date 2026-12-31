import type { AuthContext } from './auth';
import { randomCode, sha256Base64Url } from './crypto';
import { ApiError, json, noContent, nowIso, readJson, str } from './http';

// 32-char unambiguous Crockford-style alphabet (divides 256 cleanly for randomCode)
const KEY_ALPHABET = '23456789ABCDEFGHJKLMNPQRSTUVWXYZ';

interface PlanSpec {
  id: 'pro_monthly' | 'pro_yearly' | 'pro_lifetime';
  tier: 'pro_monthly' | 'pro_yearly' | 'pro_lifetime';
  durationDays: number | null;
  priceVnd: number;
}

const PLAN_SPECS: Record<string, PlanSpec> = {
  pro_monthly: { id: 'pro_monthly', tier: 'pro_monthly', durationDays: 30, priceVnd: 49000 },
  pro_yearly: { id: 'pro_yearly', tier: 'pro_yearly', durationDays: 365, priceVnd: 399000 },
  pro_lifetime: { id: 'pro_lifetime', tier: 'pro_lifetime', durationDays: null, priceVnd: 899000 },
};

interface EntitlementRow {
  user_id: string;
  tier: string;
  source: string;
  note: string;
  granted_at: string;
  expires_at: string | null;
}

interface BillingSettingsRow {
  bank_bin: string;
  bank_short_name: string;
  account_number: string;
  account_name: string;
  support_contact: string;
}

interface LicenseKeyRow {
  id: string;
  code_prefix: string;
  plan_id: string;
  duration_days: number | null;
  note: string;
  status: string;
  created_at: string;
  redeemed_by_email: string | null;
  redeemed_at: string | null;
}

interface BillingRoles {
  is_admin: number;
  is_founder: number;
}

async function loadBillingRoles(env: Env, userId: string): Promise<BillingRoles | null> {
  return env.DB.prepare('SELECT is_admin, is_founder FROM billing_account_roles WHERE user_id = ?1')
    .bind(userId)
    .first<BillingRoles>();
}

async function requireBillingAdmin(env: Env, auth: AuthContext): Promise<void> {
  const roles = await loadBillingRoles(env, auth.uid);
  if (roles?.is_admin !== 1) {
    throw new ApiError(403, 'forbidden', 'Chỉ quản trị viên thanh toán mới có quyền thực hiện thao tác này.');
  }
}

function buildTransferCode(auth: AuthContext): string {
  const local = auth.email
    .split('@')[0]
    .replace(/[^a-zA-Z0-9]/g, '')
    .toUpperCase()
    .slice(0, 12);
  const uidPart = auth.uid.replaceAll('-', '').toUpperCase().slice(0, 4);
  return `AMCPRO ${local || 'USER'} ${uidPart || '0000'}`.trim();
}

async function loadPaymentConfig(env: Env) {
  const row = await env.DB.prepare(
    'SELECT bank_bin, bank_short_name, account_number, account_name, support_contact FROM billing_settings WHERE id = 1',
  ).first<BillingSettingsRow>();
  return {
    bankBin: row?.bank_bin ?? '',
    bankShortName: row?.bank_short_name ?? '',
    accountNumber: row?.account_number ?? '',
    accountName: row?.account_name ?? '',
    supportContact: row?.support_contact ?? '',
  };
}

async function resolveEntitlement(env: Env, userId: string, roles: BillingRoles | null) {
  if (roles?.is_founder === 1) {
    return {
      tier: 'founder_lifetime',
      source: 'founder',
      note: 'Mở khóa mặc định trọn đời',
      grantedAt: null,
      expiresAt: null,
    };
  }
  const row = await env.DB.prepare(
    'SELECT user_id, tier, source, note, granted_at, expires_at FROM user_entitlements WHERE user_id = ?1',
  )
    .bind(userId)
    .first<EntitlementRow>();
  if (!row || row.tier === 'free') {
    return { tier: 'free', source: 'default', note: '', grantedAt: null, expiresAt: null };
  }
  if (row.expires_at && Date.parse(row.expires_at) <= Date.now()) {
    return {
      tier: 'free',
      source: 'expired',
      note: row.note,
      grantedAt: row.granted_at,
      expiresAt: row.expires_at,
    };
  }
  return {
    tier: row.tier,
    source: row.source,
    note: row.note,
    grantedAt: row.granted_at,
    expiresAt: row.expires_at,
  };
}

function computeNewExpiry(existing: EntitlementRow | null, durationDays: number | null, nowMs: number): string | null {
  if (durationDays === null) return null;
  if (existing && (existing.tier === 'pro_lifetime' || existing.tier === 'founder_lifetime')) {
    return null;
  }
  const existingEnd = existing?.expires_at ? Date.parse(existing.expires_at) : 0;
  const anchorMs = Number.isFinite(existingEnd) && existingEnd > nowMs ? existingEnd : nowMs;
  return new Date(anchorMs + durationDays * 24 * 60 * 60 * 1000).toISOString();
}

export async function billingStatus(env: Env, auth: AuthContext): Promise<Response> {
  const [roles, paymentConfig] = await Promise.all([
    loadBillingRoles(env, auth.uid),
    loadPaymentConfig(env),
  ]);
  return json({
    entitlement: await resolveEntitlement(env, auth.uid, roles),
    paymentConfig,
    isAdmin: roles?.is_admin === 1,
    transferCode: buildTransferCode(auth),
  });
}

export async function redeemLicenseKey(request: Request, env: Env, auth: AuthContext): Promise<Response> {
  const body = await readJson(request);
  const rawCode = str(body.code).toUpperCase().replace(/\s+/g, '');
  if (!rawCode || rawCode.length < 10) {
    throw new ApiError(400, 'invalid-key', 'Mã kích hoạt Pro không hợp lệ.');
  }
  const codeHash = await sha256Base64Url(rawCode);
  const keyRow = await env.DB.prepare(
    'SELECT id, plan_id, duration_days, note, status FROM pro_license_keys WHERE code_hash = ?1',
  )
    .bind(codeHash)
    .first<{ id: string; plan_id: string; duration_days: number | null; note: string; status: string }>();

  if (!keyRow) {
    throw new ApiError(404, 'key-not-found', 'Không tìm thấy mã kích hoạt Pro này.');
  }
  if (keyRow.status === 'redeemed') {
    throw new ApiError(409, 'key-already-used', 'Mã kích hoạt này đã được sử dụng.');
  }
  if (keyRow.status === 'revoked') {
    throw new ApiError(410, 'key-revoked', 'Mã kích hoạt này đã bị thu hồi.');
  }

  const plan = PLAN_SPECS[keyRow.plan_id];
  if (!plan) {
    throw new ApiError(500, 'invalid-plan', 'Gói kích hoạt của mã không hợp lệ.');
  }

  const now = nowIso();
  const claim = await env.DB.prepare(
    `UPDATE pro_license_keys
     SET status = 'redeemed', redeemed_by_uid = ?2, redeemed_by_email = ?3, redeemed_at = ?4
     WHERE id = ?1 AND status = 'active'`,
  )
    .bind(keyRow.id, auth.uid, auth.email, now)
    .run();
  if ((claim.meta.changes ?? 0) === 0) {
    throw new ApiError(409, 'key-already-used', 'Mã kích hoạt này đã được sử dụng.');
  }

  const existing = await env.DB.prepare(
    'SELECT user_id, tier, source, note, granted_at, expires_at FROM user_entitlements WHERE user_id = ?1',
  )
    .bind(auth.uid)
    .first<EntitlementRow>();

  const nextTier =
    existing && (existing.tier === 'pro_lifetime' || existing.tier === 'founder_lifetime')
      ? existing.tier
      : plan.tier;
  const durationDays = keyRow.duration_days ?? plan.durationDays;
  const expiresAt = computeNewExpiry(existing, durationDays, Date.now());

  await env.DB.prepare(
    `INSERT INTO user_entitlements (user_id, tier, source, note, granted_by_uid, granted_at, expires_at, updated_at)
     VALUES (?1, ?2, 'license_key', ?3, ?4, ?5, ?6, ?5)
     ON CONFLICT(user_id) DO UPDATE SET
       tier = excluded.tier,
       source = excluded.source,
       note = excluded.note,
       granted_at = excluded.granted_at,
       expires_at = excluded.expires_at,
       updated_at = excluded.updated_at`,
  )
    .bind(auth.uid, nextTier, keyRow.note, auth.uid, now, expiresAt)
    .run();

  const roles = await loadBillingRoles(env, auth.uid);
  return json({ entitlement: await resolveEntitlement(env, auth.uid, roles) });
}

export async function listAdminLicenseKeys(env: Env, auth: AuthContext): Promise<Response> {
  await requireBillingAdmin(env, auth);
  const { results } = await env.DB.prepare(
    `SELECT id, code_prefix, plan_id, duration_days, note, status, created_at, redeemed_by_email, redeemed_at
     FROM pro_license_keys
     ORDER BY created_at DESC
     LIMIT 100`,
  ).all<LicenseKeyRow>();

  return json({
    keys: results.map((row) => ({
      id: row.id,
      codePrefix: row.code_prefix,
      planId: row.plan_id,
      durationDays: row.duration_days,
      note: row.note,
      status: row.status,
      createdAt: row.created_at,
      redeemedByEmail: row.redeemed_by_email ?? '',
      redeemedAt: row.redeemed_at,
    })),
  });
}

export async function createAdminLicenseKey(request: Request, env: Env, auth: AuthContext): Promise<Response> {
  await requireBillingAdmin(env, auth);
  const body = await readJson(request);
  const planId = str(body.planId);
  const plan = PLAN_SPECS[planId];
  if (!plan) {
    throw new ApiError(400, 'invalid-plan', 'Gói Pro phải là pro_monthly, pro_yearly hoặc pro_lifetime.');
  }
  const note = str(body.note).slice(0, 120);
  const seg1 = randomCode(KEY_ALPHABET, 4);
  const seg2 = randomCode(KEY_ALPHABET, 4);
  const seg3 = randomCode(KEY_ALPHABET, 4);
  const rawCode = `AMC-PRO-${seg1}-${seg2}-${seg3}`;
  const codePrefix = `AMC-PRO-${seg1}-••••`;
  const codeHash = await sha256Base64Url(rawCode);
  const id = crypto.randomUUID();
  const now = nowIso();

  await env.DB.prepare(
    `INSERT INTO pro_license_keys
       (id, code_hash, code_prefix, plan_id, duration_days, note, status, created_by_uid, created_at)
     VALUES (?1, ?2, ?3, ?4, ?5, ?6, 'active', ?7, ?8)`,
  )
    .bind(id, codeHash, codePrefix, plan.id, plan.durationDays, note, auth.uid, now)
    .run();

  return json(
    {
      key: {
        id,
        code: rawCode,
        codePrefix,
        planId: plan.id,
        durationDays: plan.durationDays,
        note,
        status: 'active',
        createdAt: now,
        redeemedByEmail: '',
        redeemedAt: null,
      },
    },
    201,
  );
}

export async function revokeAdminLicenseKey(env: Env, auth: AuthContext, keyId: string): Promise<Response> {
  await requireBillingAdmin(env, auth);
  const result = await env.DB.prepare(
    `UPDATE pro_license_keys SET status = 'revoked' WHERE id = ?1 AND status = 'active'`,
  )
    .bind(keyId)
    .run();
  if ((result.meta.changes ?? 0) === 0) {
    throw new ApiError(404, 'key-not-active', 'Không tìm thấy mã đang hoạt động để thu hồi.');
  }
  return noContent();
}

export async function adminGrantPro(request: Request, env: Env, auth: AuthContext): Promise<Response> {
  await requireBillingAdmin(env, auth);
  const body = await readJson(request);
  const userId = str(body.userId);
  const planId = str(body.planId);
  const note = str(body.note).slice(0, 120);

  if (!userId) {
    throw new ApiError(400, 'invalid-user-id', 'Cần nhập ID tài khoản AMC.');
  }

  const user = await env.DB.prepare('SELECT id FROM users WHERE id = ?1')
    .bind(userId)
    .first<{ id: string }>();
  if (!user) {
    throw new ApiError(404, 'user-not-found', 'Không tìm thấy ID tài khoản AMC này.');
  }

  const roles = await loadBillingRoles(env, user.id);
  if (planId === 'free') {
    if (roles?.is_founder === 1) {
      throw new ApiError(400, 'cannot-revoke-founder', 'Không thể thu hồi Pro của tài khoản Founder mặc định.');
    }
    await env.DB.prepare('DELETE FROM user_entitlements WHERE user_id = ?1').bind(user.id).run();
    return json({ entitlement: await resolveEntitlement(env, user.id, roles) });
  }

  const plan = PLAN_SPECS[planId];
  if (!plan) {
    throw new ApiError(400, 'invalid-plan', 'Gói Pro phải là pro_monthly, pro_yearly, pro_lifetime hoặc free.');
  }

  const existing = await env.DB.prepare(
    'SELECT user_id, tier, source, note, granted_at, expires_at FROM user_entitlements WHERE user_id = ?1',
  )
    .bind(user.id)
    .first<EntitlementRow>();
  const now = nowIso();
  const expiresAt = computeNewExpiry(existing, plan.durationDays, Date.now());

  await env.DB.prepare(
    `INSERT INTO user_entitlements (user_id, tier, source, note, granted_by_uid, granted_at, expires_at, updated_at)
     VALUES (?1, ?2, 'admin_grant', ?3, ?4, ?5, ?6, ?5)
     ON CONFLICT(user_id) DO UPDATE SET
       tier = excluded.tier,
       source = excluded.source,
       note = excluded.note,
       granted_by_uid = excluded.granted_by_uid,
       granted_at = excluded.granted_at,
       expires_at = excluded.expires_at,
       updated_at = excluded.updated_at`,
  )
    .bind(user.id, plan.tier, note, auth.uid, now, expiresAt)
    .run();

  return json({ entitlement: await resolveEntitlement(env, user.id, roles) });
}

export async function updateAdminPaymentConfig(
  request: Request,
  env: Env,
  auth: AuthContext,
): Promise<Response> {
  await requireBillingAdmin(env, auth);
  const body = await readJson(request);
  const bankBin = str(body.bankBin).replace(/\s+/g, '').slice(0, 16);
  const bankShortName = str(body.bankShortName).slice(0, 32);
  const accountNumber = str(body.accountNumber).replace(/\s+/g, '').slice(0, 40);
  const accountName = str(body.accountName).slice(0, 80);
  const supportContact = str(body.supportContact).slice(0, 120);
  const now = nowIso();

  await env.DB.prepare(
    `INSERT INTO billing_settings
       (id, bank_bin, bank_short_name, account_number, account_name, support_contact, updated_by_uid, updated_at)
     VALUES (1, ?1, ?2, ?3, ?4, ?5, ?6, ?7)
     ON CONFLICT(id) DO UPDATE SET
       bank_bin = excluded.bank_bin,
       bank_short_name = excluded.bank_short_name,
       account_number = excluded.account_number,
       account_name = excluded.account_name,
       support_contact = excluded.support_contact,
       updated_by_uid = excluded.updated_by_uid,
       updated_at = excluded.updated_at`,
  )
    .bind(bankBin, bankShortName, accountNumber, accountName, supportContact, auth.uid, now)
    .run();

  return json({ paymentConfig: await loadPaymentConfig(env) });
}
