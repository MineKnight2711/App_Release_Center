-- Provision billing privileges only for independently confirmed AMC user IDs.
-- Existing email addresses are deliberately not used to seed this table.
CREATE TABLE billing_account_roles (
  user_id TEXT PRIMARY KEY NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  is_admin INTEGER NOT NULL DEFAULT 0 CHECK (is_admin IN (0, 1)),
  is_founder INTEGER NOT NULL DEFAULT 0 CHECK (is_founder IN (0, 1))
);
