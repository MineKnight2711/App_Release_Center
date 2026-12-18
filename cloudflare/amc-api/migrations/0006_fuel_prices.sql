-- Times are Unix seconds. Market dates use UTC+7. Prices are integer VND/litre.
CREATE TABLE fuel_samples (
  source TEXT NOT NULL,
  product TEXT NOT NULL,
  bucket INTEGER NOT NULL,
  checked_at INTEGER NOT NULL,
  source_at INTEGER NOT NULL,
  zone1 INTEGER NOT NULL CHECK (zone1 > 0),
  zone2 INTEGER NOT NULL CHECK (zone2 >= zone1),
  adjustment_change INTEGER,
  zone2_adjustment_change INTEGER,
  PRIMARY KEY (source, product, bucket)
) WITHOUT ROWID;

CREATE TABLE fuel_daily (
  source TEXT NOT NULL,
  product TEXT NOT NULL,
  day TEXT NOT NULL,
  zone1 INTEGER NOT NULL CHECK (zone1 > 0),
  zone2 INTEGER CHECK (zone2 IS NULL OR zone2 >= zone1),
  origin TEXT NOT NULL CHECK (origin IN ('observed', 'history')),
  PRIMARY KEY (source, product, day)
) WITHOUT ROWID;

CREATE TABLE fuel_sync (
  task TEXT PRIMARY KEY,
  next_at INTEGER NOT NULL
) WITHOUT ROWID;
