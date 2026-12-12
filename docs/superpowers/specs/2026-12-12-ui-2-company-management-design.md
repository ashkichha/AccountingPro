# UI-2 Company Management and Database Provisioning Design

**Status:** Approved by the user on 2026-12-12.
**Repository:** ashkichha/AccountingPro
**Branch:** feature/ui-1-login-company-dashboard
**Governing rule:** GDR-002 — Phase Lock & Controlled Change Policy

## Intent

Turn the UI-1 company-selection preview into a real company-first workflow. Users must be able to maintain companies, create and select financial years, map each Company + Financial Year to its own operational SQL Server database, validate connections, and return to recently used company contexts. The central registry is named `AccountingPro_Control`.

## Approaches considered

1. **Separate central registry database (selected):** `AccountingPro_Control` stores company identity, financial-year metadata, operational database mappings, and recent-use context. Each Company + Financial Year continues to use a separate operational database. This keeps registry concerns separate from accounting transactions and supports a clear company-first workflow.
2. **One shared database for registry and all companies:** rejected because it mixes central control data with company/FY accounting data and weakens the established isolation boundary.
3. **Registry embedded in each operational database:** rejected because company discovery and selection would require opening company databases before knowing their locations, and there would be no single source of truth for all companies.

## Goals and scope

- Replace UI-1 demo-only company and FY records with persisted company registry records.
- Create, edit, list, activate/deactivate, and select companies.
- Create, list, and select financial years under a company.
- Map each Company + FY to one operational SQL Server database.
- Validate SQL Server connectivity and target database state before activation/use.
- Provide a safe, explicit provisioning workflow for a new operational database.
- Display useful validation and provisioning errors without losing entered metadata.
- Record and show recent company/FY contexts for the current application/user context.
- Preserve the accepted UI-1 navigation, session, Home, Close Company, Sign out, and workspace-selection behavior.
- Keep the three workspace names exactly MAGIC, PRIME, and COUNTER.

## Non-goals

- No changes to the accepted UI-1 behavior except replacing preview-only company/FY data with persisted records where required.
- No accounting voucher, inventory, GST, or ledger feature implementation.
- No real authentication, role/permission system, or user administration unless already separately approved.
- No migration execution against `AccountingPro_Test`.
- No automatic execution of proposed/unapproved SQL scripts.
- No fabricated missing migration files, including 010E or 011A/011B.
- No backup/restore, database deletion, or automatic overwrite of an existing operational database.
- No merge to `main`.

## Architecture

### Central registry

A dedicated SQL Server database named `AccountingPro_Control` is the central registry. Its logical responsibilities are:

- Company records and their active/inactive state.
- Financial-year records belonging to a company.
- A one-to-one operational database mapping for each Company + FY.
- Recent company/FY context metadata.

The registry stores connection/mapping metadata, not operational accounting transactions. Exact tables, constraints, indexes, and schema versioning will be specified in the implementation plan and reviewed before any SQL is applied.

### Operational databases

Each Company + Financial Year maps to a separate operational database. The existing database design and scripts describe this boundary. The operational schema must only be provisioned from an explicitly approved, complete migration baseline. A script marked PROPOSED, TEST ONLY, or NOT PRODUCTION APPROVED is not an approved provisioning baseline.

### Application boundaries

- WPF presentation remains in the existing `net10.0-windows` application.
- Company/FY workflow and validation rules belong in application/domain services, not code-behind.
- Registry persistence and SQL Server connectivity belong behind repository/connection abstractions.
- Operational database provisioning is a separate explicit service and must not run implicitly during company selection.
- UI-1's active Company + FY + Workspace context remains the source for the workspace shell.

## Safety and data rules

- `AccountingPro_Test` is authoritative existing data and must not be altered by UI-2 without separate explicit approval.
- No registry or operational schema changes are to be applied to a live/existing database merely by running the application.
- Before provisioning, validate server connectivity, target database name, existence, and approved migration baseline.
- If the target database already exists, stop and explain; never overwrite or reinitialize it.
- Provisioning must require an explicit user confirmation and show the exact server/database target.
- Migration execution must be checksum/version aware and must never rerun an already applied migration.
- Do not invent unavailable migration scripts or treat the separate uncommitted SQL archive as repository content.
- Connection strings/secrets must not be written to logs or committed to source control.
- Failed operations must leave registry records and mappings in a consistent, recoverable state.

## User flow

1. Login opens the Company Management Dashboard, preserving UI-1 navigation.
2. Open Company displays persisted companies and actions to create/edit/activate/deactivate.
3. Selecting a company opens its financial-year list.
4. The user selects an existing FY or creates a new FY.
5. The app resolves the Company + FY database mapping and validates connectivity/database readiness.
6. If no mapping exists, the user can configure a target database and explicitly start the safe provisioning flow only when an approved baseline is available.
7. On successful validation, the user continues to workspace selection (MAGIC, PRIME, COUNTER) or the remembered default, following UI-1 semantics.
8. Home returns to Dashboard retaining the selected company/FY; Close Company clears active company context; Sign out clears the session.
9. Recent company/FY contexts are available from the Dashboard.

## Builder decisions

The implementation may choose concrete repository/service class names and a minimal registry schema consistent with these boundaries. Prefer the existing project conventions and avoid unnecessary dependencies. SQL Server version compatibility must respect the existing project baseline. Any decision that would require modifying `AccountingPro_Test`, changing the accepted UI-1 contract, or applying an unapproved operational migration is outside builder discretion and requires separate user approval.

## Acceptance criteria

- Company CRUD/status operations persist in `AccountingPro_Control`.
- A company can have multiple financial years; each Company + FY has at most one operational database mapping.
- A Company + FY cannot be activated for accounting use until its mapping and database readiness have been validated.
- Creating a company or FY does not silently create or modify an operational database.
- Provisioning is explicit, target-confirmed, and blocked if the database exists or no approved complete migration baseline is available.
- Failed connection/provisioning attempts show actionable errors and do not corrupt registry mappings.
- Recent company/FY contexts are shown and can be reopened after application restart.
- UI-1 Home, Close Company, Sign out, and workspace selection semantics remain unchanged.
- `main` remains untouched; all work stays on the approved feature branch.
- User verifies the build and end-to-end flow on their Windows computer before UI-2 is accepted and locked.
