-- Times are Unix seconds. Market dates use UTC+7.
CREATE TABLE gold_samples (
  source TEXT NOT NULL,
  product TEXT NOT NULL,
  bucket INTEGER NOT NULL,
  checked_at INTEGER NOT NULL,
  source_at INTEGER NOT NULL,
  buy INTEGER NOT NULL CHECK (buy > 0),
  sell INTEGER NOT NULL CHECK (sell >= buy),
  PRIMARY KEY (source, product, bucket)
) WITHOUT ROWID;

CREATE TABLE gold_daily (
  source TEXT NOT NULL,
  product TEXT NOT NULL,
  day TEXT NOT NULL,
  buy INTEGER NOT NULL CHECK (buy > 0),
  sell INTEGER NOT NULL CHECK (sell >= buy),
  origin TEXT NOT NULL CHECK (origin IN ('observed', 'history')),
  PRIMARY KEY (source, product, day)
) WITHOUT ROWID;

CREATE TABLE gold_sync (
  task TEXT PRIMARY KEY,
  next_at INTEGER NOT NULL
) WITHOUT ROWID;
