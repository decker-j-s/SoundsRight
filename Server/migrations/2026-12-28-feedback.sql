-- Adds the 👎 columns to a database made before 2026-12-28. Run once:
--   npx wrangler d1 execute accuracy-keyboard --remote --file migrations/2026-12-28-feedback.sql
ALTER TABLE checks ADD COLUMN feedback TEXT;
ALTER TABLE checks ADD COLUMN feedback_at TEXT;
