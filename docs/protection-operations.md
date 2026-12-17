# Twinnie protection operations

## Vercel

The project uses baseline response security headers from `vercel.json`.
Vercel Firewall is enabled. Managed WAF signatures currently run in log mode;
review false positives before changing them to challenge or deny.
Preview deployments require Vercel SSO. Production remains accessible to
Twinnie users through the application's Supabase login.

Web Analytics is enabled. Runtime errors can be reviewed in Vercel Observability.
Vercel runtime alerts are not configured by this repository file.

## Rate limiting

The Supabase SQL schema adds a database-enforced limit of 30 calls per user
per rolling minute to `public.save_erp_state`. This applies to authenticated
ERP writes, not to Supabase Auth sign-in requests. Supabase Auth has separate
provider-level rate limits; review Authentication > Rate Limits in the
Supabase dashboard. Do not disable Supabase's built-in limits.

After merging this branch, run the updated `supabase/schema.sql` in the
Supabase SQL Editor before relying on the new database write limit.

## Encrypted off-site backup

The GitHub Actions workflow `.github/workflows/supabase-backup.yml` runs
daily at 02:17 UTC and can also be run manually. It creates a PostgreSQL
custom-format dump, encrypts it with AES-256-CBC/PBKDF2, and stores the
encrypted result as a private-repository Actions artifact for up to 90 days.

Before the workflow can run, add these repository Actions secrets in
GitHub > Settings > Secrets and variables > Actions:

- `SUPABASE_DB_URL`: the direct PostgreSQL connection URI from Supabase
  Database settings. Do not put this value in source code or commit it.
- `BACKUP_ENCRYPTION_PASSPHRASE`: a long, unique passphrase stored safely
  outside GitHub as well. Losing it makes encrypted backups unrecoverable.

The first run should be started manually and checked for a successful artifact.
Download the artifact and test decryption/restore in a separate test database.
Do not restore over production as a test.

Important: GitHub Actions artifacts expire after 90 days. This is a secondary
off-site copy, not permanent archival storage or a substitute for Supabase's
native backups/PITR. For long-term retention, copy encrypted artifacts to a
separate S3-compatible bucket or other independent storage with its own
retention policy. No production database is modified by this workflow.
