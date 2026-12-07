# Scheduled Snowflake snapshot

The workflow in `.github/workflows/snowflake-backup.yml` archives `DB_C1_G3` once per day at 01:00 Singapore time and can also be run manually. Each run writes a versioned snapshot under `backups/DB_C1_G3/` and commits it to this repository. It stores compressed newline-delimited JSON for every base table, `GET_DDL` output for those tables, view DDL, a manifest, and compressed-file checksums.

This uses the `WH_C1_G3` warehouse only to run queries. A Snowflake warehouse is compute; the database being backed up is `DB_C1_G3`.

## GitHub Actions setup

The job uses key-pair authentication, not a browser sign-in or password login. Configure a Snowflake user with a public key and a role that can read the database's base tables and view definitions. Give that role only the read access needed for the project. Then add these values under **Settings → Secrets and variables → Actions** in the `dataroute` repository:

| Secret | Value |
|---|---|
| `SNOWFLAKE_ACCOUNT` | Snowflake account identifier |
| `SNOWFLAKE_USER` | User with the public key registered |
| `SNOWFLAKE_PRIVATE_KEY` | Matching private key in PEM format |
| `SNOWFLAKE_PRIVATE_KEY_PASSWORD` | Key passphrase, if the private key is encrypted |
| `SNOWFLAKE_ROLE` | Optional read-only role name |

Never commit the private key or its passphrase. After adding the secrets, merge this workflow onto the repository's default branch and run **Actions → Snowflake database snapshot → Run workflow** once to confirm the account and network allow the export. Scheduled runs use that default branch.

## Backup scope and limits

This captures base-table rows and table DDL plus view DDL. It does not capture stages, file formats, sequences, tasks, streams, procedures, functions, or policies. The manifest lists those omissions. Tables larger than 90 MiB after compression stop the run to avoid GitHub's per-file limit. The repository history retains prior snapshots, so it grows as changed data accumulates; this is suitable for a small classroom dataset, not a production disaster-recovery system. Anyone can read files in the public `dataroute` repository.

The JSONL data files preserve SQL NULLs, decimals, dates, timestamps, times, and binary values with explicit type tags. To recover the database, recreate schemas and tables from the DDL in `manifest.json`, then load the corresponding JSONL files with type-aware conversion. Verify a restore in a separate test database before relying on it.

## Local verification

The exporter tests use a fake Snowflake connection and synthetic rows; they do not connect to Snowflake or contact GitHub:

```powershell
python -m unittest discover -s tests -v
```
