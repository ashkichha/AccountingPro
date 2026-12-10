# AccountingPro — Database Scripts

This folder stores the project's SQL migration source files.

- `SQL-Migrations/` contains the selected canonical migration scripts.
- `Archive/Superseded/` contains older variants for reference only.
- `PACKAGE-MANIFEST.txt` records package contents and important notes.

## Safety

This is a source-control archive, not a production deployment bundle. Do not rerun migrations already applied to a database. Check `dbo.AccountingProSchemaVersion` and script checksums first. Uploading files to GitHub does not execute SQL Server scripts.

The supplied ZIP did not include 010E or 011A/011B scripts; they are intentionally not fabricated.