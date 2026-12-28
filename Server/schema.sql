-- The server's database. Apply with:
--   npx wrangler d1 execute accuracy-keyboard --remote --file schema.sql
-- Safe to run again: it only creates what's missing. It doesn't add columns to
-- a table that already exists; those changes are in migrations/.

-- Daily limits: one row per device, per day (UTC), per kind of request.
-- kind is "check" or "all"; device "*" is everyone together (the safety cap).
CREATE TABLE IF NOT EXISTS usage (
  device TEXT NOT NULL,
  day    TEXT NOT NULL,   -- 2026-12-19
  kind   TEXT NOT NULL,
  count  INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (device, day, kind)
);

-- The inbox: requests from devices that turned sharing on. Nothing is saved
-- for anyone else. data.py pulls these into the dataset (data/examples.jsonl).
CREATE TABLE IF NOT EXISTS checks (
  id             TEXT PRIMARY KEY,  -- random, sent back to the app so it can report what the user did
  created        TEXT NOT NULL,     -- when (UTC)
  device         TEXT NOT NULL,     -- the anonymous device ID, not a name
  task           TEXT NOT NULL,     -- check, grade, drill-grade
  model          TEXT,              -- the model that actually answered (a fallback model if Sonnet declined)
  prompt_version TEXT,              -- fingerprint of the prompt; changes whenever the prompt changes
  effort         TEXT,
  user           TEXT NOT NULL,     -- what was sent (the message, with a [tone: …] line if not casual)
  answer         TEXT,              -- Claude's JSON answer
  stop_reason    TEXT,
  ms             INTEGER,           -- how long Claude took
  action         TEXT,              -- what the user did next: replace / undo / native
  action_at      TEXT,
  feedback       TEXT,              -- 👎: wrong / already_fine / wrong_meaning / still_off / bad_reason / missed
  feedback_at    TEXT
);
CREATE INDEX IF NOT EXISTS checks_created ON checks (created);

-- "Delete my data" requests. The server deletes the device's checks right
-- away; this list tells data.py to remove them from the library on the Mac
-- too (next `python3 data.py inbox`). Only the anonymous ID and the time.
CREATE TABLE IF NOT EXISTS deletions (
  device TEXT NOT NULL,
  at     TEXT NOT NULL
);
