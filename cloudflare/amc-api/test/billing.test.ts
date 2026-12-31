import { env } from 'cloudflare:test';
import { exports } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';

async function call(method: string, path: string, token: string, body?: unknown) {
  const response = await exports.default.fetch(
    new Request(`https://amc-api.test/v1/billing/${path}`, {
      method,
      headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
      body: body === undefined ? undefined : JSON.stringify(body),
    }),
  );
  const text = await response.text();
  return { status: response.status, body: text ? (JSON.parse(text) as any) : null };
}

async function createUser(email: string) {
  const existing = await env.DB.prepare('SELECT id FROM users WHERE email = ?')
    .bind(email)
    .first<{ id: string }>();
  const uid = existing?.id ?? crypto.randomUUID();
  const token = `amc_${crypto.randomUUID()}`;
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(token));
  const hash = btoa(String.fromCharCode(...new Uint8Array(digest)))
    .replaceAll('+', '-')
    .replaceAll('/', '_')
    .replace(/=+$/, '');
  const now = new Date().toISOString();
  const stmts = [];
  if (!existing) {
    stmts.push(
      env.DB.prepare(
        'INSERT INTO users(id,email,password_salt,password_hash,created_at,updated_at) VALUES (?,?,?,?,?,?)',
      ).bind(uid, email, 's', 'h', now, now),
    );
  }
  stmts.push(
    env.DB.prepare(
      'INSERT INTO sessions(token_hash,user_id,created_at,expires_at) VALUES (?,?,?,?)',
    ).bind(hash, uid, now, new Date(Date.now() + 86400000).toISOString()),
  );
  await env.DB.batch(stmts);
  return { uid, email, token };
}

async function provisionRoles(uid: string, admin: boolean, founder: boolean) {
  await env.DB.prepare(
    'INSERT INTO billing_account_roles (user_id, is_admin, is_founder) VALUES (?1, ?2, ?3)',
  ).bind(uid, Number(admin), Number(founder)).run();
}

describe('pro billing', () => {
  it('keeps admin and founder privileges attached to provisioned account IDs', async () => {
    const ownerEmail = 'owner@test.invalid';
    const owner = await createUser(ownerEmail);
    const founder = await createUser('founder@test.invalid');
    await provisionRoles(owner.uid, true, true);
    await provisionRoles(founder.uid, false, true);

    await env.DB.prepare('UPDATE users SET email = ?1 WHERE id = ?2')
      .bind('updated-owner@test.invalid', owner.uid)
      .run();
    const regular = await createUser(ownerEmail);

    const ownerRes = await call('GET', 'status', owner.token);
    expect(ownerRes.status).toBe(200);
    expect(ownerRes.body.entitlement.tier).toBe('founder_lifetime');
    expect(ownerRes.body.isAdmin).toBe(true);

    const founderRes = await call('GET', 'status', founder.token);
    expect(founderRes.body.entitlement.tier).toBe('founder_lifetime');
    expect(founderRes.body.isAdmin).toBe(false);

    const regularRes = await call('GET', 'status', regular.token);
    expect(regularRes.body.entitlement.tier).toBe('free');
    expect(regularRes.body.isAdmin).toBe(false);
    expect(regularRes.body.transferCode).toContain('AMCPRO');
    expect((await call('GET', 'admin/keys', regular.token)).status).toBe(403);
    expect((await call('GET', 'admin/keys', founder.token)).status).toBe(403);
    expect((await call('GET', 'admin/keys', owner.token)).status).toBe(200);
  });

  it('lets owner issue/revoke keys, configure VietQR, grant Pro, and lets buyers redeem once', async () => {
    const owner = await createUser('billing-owner@test.invalid');
    await provisionRoles(owner.uid, true, false);
    const buyer = await createUser('customer@test.invalid');

    // 1. Configure VietQR payment bank details
    const cfgRes = await call('PUT', 'admin/payment-config', owner.token, {
      bankBin: '970422',
      bankShortName: 'MB',
      accountNumber: '0987654321',
      accountName: 'HUYNH PHUOC DAT',
      supportContact: 'Zalo 0900000000',
    });
    expect(cfgRes.status).toBe(200);
    expect(cfgRes.body.paymentConfig.bankBin).toBe('970422');

    // Buyer sees configured payment details
    const buyerStatus = await call('GET', 'status', buyer.token);
    expect(buyerStatus.body.paymentConfig.accountNumber).toBe('0987654321');

    // 2. Owner creates two keys: one to redeem, one to revoke
    const key1 = await call('POST', 'admin/keys', owner.token, {
      planId: 'pro_yearly',
      note: 'Khach CK VietQR',
    });
    expect(key1.status).toBe(201);
    expect(key1.body.key.code).toMatch(/^AMC-PRO-[A-Z0-9]{4}-[A-Z0-9]{4}-[A-Z0-9]{4}$/);

    const key2 = await call('POST', 'admin/keys', owner.token, {
      planId: 'pro_monthly',
      note: 'Revoke test',
    });
    expect((await call('DELETE', `admin/keys/${key2.body.key.id}`, owner.token)).status).toBe(204);
    expect((await call('POST', 'redeem', buyer.token, { code: key2.body.key.code })).status).toBe(410);

    // 3. Buyer redeems key1 -> unlocks pro_yearly, second redeem fails with 409
    const redeemRes = await call('POST', 'redeem', buyer.token, { code: key1.body.key.code });
    expect(redeemRes.status).toBe(200);
    expect(redeemRes.body.entitlement.tier).toBe('pro_yearly');
    expect(redeemRes.body.entitlement.expiresAt).toBeTruthy();

    const secondRedeem = await call('POST', 'redeem', buyer.token, { code: key1.body.key.code });
    expect(secondRedeem.status).toBe(409);

    // Direct grants require an account ID.
    expect((await call('POST', 'admin/grant', owner.token, {
      email: buyer.email,
      planId: 'pro_lifetime',
    })).status).toBe(400);
    const grantRes = await call('POST', 'admin/grant', owner.token, {
      userId: buyer.uid,
      planId: 'pro_lifetime',
      note: 'Upgrade lifetime',
    });
    expect(grantRes.status).toBe(200);
    expect(grantRes.body.entitlement.tier).toBe('pro_lifetime');
    expect(grantRes.body.entitlement.expiresAt).toBeNull();

    const revokeRes = await call('POST', 'admin/grant', owner.token, {
      userId: buyer.uid,
      planId: 'free',
    });
    expect(revokeRes.status).toBe(200);
    expect(revokeRes.body.entitlement.tier).toBe('free');
  });
});
