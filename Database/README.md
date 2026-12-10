# AccountingPro — Database Scripts

The uploaded SQL source archive has been inspected. Its selected migration files and superseded variants are prepared in the separate `AccountingPro_SQL_Migrations.zip` package, but that archive has **not yet been committed to this repository**.

The GitHub connection has repository write access. The current connector can create text files and Git blobs, but it does not provide a direct local-file/binary upload operation for the ZIP attachment. No SQL files are represented as uploaded until they are actually committed.

## Safety

Do not rerun migrations already applied to a database. Check `dbo.AccountingProSchemaVersion` and script checksums first. Publishing source files to GitHub does not execute SQL Server scripts.

The supplied archive did not include 010E or 011A/011B scripts; they are not fabricated.