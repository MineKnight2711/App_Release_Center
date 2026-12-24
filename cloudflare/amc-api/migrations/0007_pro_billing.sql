-- AMC Pro billing entitlements, single-use license keys, and VietQR payment settings.
-- Timestamps are ISO-8601 UTC strings.

CREATE TABLE user_entitlements (
  user_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  tier TEXT NOT NULL CHECK (tier IN ('free', 'pro_monthly', 'pro_yearly', 'pro_lifetime', 'founder_lifetime')),
  source TEXT NOT NULL DEFAULT 'license_key',
  note TEXT NOT NULL DEFAULT '',
  granted_by_uid TEXT,
  granted_at TEXT NOT NULL,
  expires_at TEXT,
  updated_at TEXT NOT NULL
);

CREATE TABLE pro_license_keys (
  id TEXT PRIMARY KEY,
  code_hash TEXT NOT NULL UNIQUE,
  code_prefix TEXT NOT NULL,
  plan_id TEXT NOT NULL CHECK (plan_id IN ('pro_monthly', 'pro_yearly', 'pro_lifetime')),
  duration_days INTEGER,
  note TEXT NOT NULL DEFAULT '',
  status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'redeemed', 'revoked')),
  created_by_uid TEXT NOT NULL REFERENCES users(id),
  created_at TEXT NOT NULL,
  redeemed_by_uid TEXT REFERENCES users(id),
  redeemed_by_email TEXT,
  redeemed_at TEXT
);
CREATE INDEX pro_license_keys_created ON pro_license_keys(created_at DESC);

CREATE TABLE billing_settings (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  bank_bin TEXT NOT NULL DEFAULT '',
  bank_short_name TEXT NOT NULL DEFAULT '',
  account_number TEXT NOT NULL DEFAULT '',
  account_name TEXT NOT NULL DEFAULT '',
  support_contact TEXT NOT NULL DEFAULT '',
  updated_by_uid TEXT,
  updated_at TEXT NOT NULL
);
