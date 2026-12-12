# UI-2 Company Management Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the UI-1 in-memory company/FY preview with persisted company management backed by a separate `AccountingPro_Control` registry, while safely validating and mapping each Company + FY to its own operational database.

**Architecture:** Keep the existing WPF application and UI-1 navigation contract. Add focused domain/application services, SQL Server registry persistence, connection validation, and a separate guarded provisioning service. The central registry stores company/FY metadata and operational database mappings; each operational database remains isolated to one Company + FY.

**Tech Stack:** C#, WPF, `.NET 10-windows`, SQL Server, existing repository conventions; introduce only the minimum required data-access and test dependencies after inspecting the project.

**Spec:** `docs/superpowers/specs/2026-12-12-ui-2-company-management-design.md`

## Global Constraints

- Keep all work on `feature/ui-1-login-company-dashboard`; do not merge or modify `main`.
- Preserve the accepted UI-1 navigation/session/workspace semantics and the exact workspace names MAGIC, PRIME, COUNTER.
- Do not alter `AccountingPro_Test` without separate explicit user approval.
- Do not automatically create or modify databases during company/FY selection.
- Do not provision an operational database without an explicitly approved, complete migration baseline.
- Never overwrite an existing operational database or rerun an applied migration.
- Do not fabricate missing migration scripts, including 010E or 011A/011B.
- Keep secrets out of source control and logs.
- User's Windows computer verification is the acceptance authority.

## Review Focus

- Empty or malformed server/database settings must fail validation without persisting an unusable mapping.
- Duplicate company identity/code and duplicate FY name/range must be rejected according to documented unique constraints.
- SQL Server unavailable, authentication denied, timeout, or permission denied must produce actionable errors without losing entered form data.
- Existing operational database target must block provisioning and must never be overwritten.
- Application restart must preserve company/FY registry records and recent contexts without changing the UI-1 session rules.

---

### Task 1: Establish testable domain contracts and test project

**Files:**
- Create: `src/AccountingPro.Core/Companies/Company.cs`
- Create: `src/AccountingPro.Core/Companies/FinancialYear.cs`
- Create: `src/AccountingPro.Core/Companies/OperationalDatabaseMapping.cs`
- Create: `src/AccountingPro.Core/Companies/CompanyContext.cs`
- Create: `tests/AccountingPro.Core.Tests/AccountingPro.Core.Tests.csproj`
- Create: focused domain test files under `tests/AccountingPro.Core.Tests/Companies/`
- Modify: `src/AccountingPro.App/AccountingPro.App.csproj` only to reference the Core project.

**Interfaces:**
- `Company`: stable ID, display name, unique company code, active state, created/updated timestamps.
- `FinancialYear`: stable ID, company ID, label, start date, end date, active state.
- `OperationalDatabaseMapping`: company ID, financial-year ID, SQL Server connection target metadata, database name, readiness state.
- `CompanyContext`: selected company, financial year, and resolved operational database target; workspace remains governed by existing UI-1 context.

- [ ] **Step 1: Write failing tests** for required fields, date-range validity, one mapping per Company + FY, and company/FY relationship validation.
- [ ] **Step 2: Run the focused tests** and confirm they fail because the contracts/validation do not exist.
- [ ] **Step 3: Implement the domain contracts and pure validation rules** without database or UI dependencies.
- [ ] **Step 4: Run the focused tests** and confirm they pass.
- [ ] **Step 5: Commit** the domain contracts and tests.

### Task 2: Define and implement the central registry schema

**Files:**
- Create: `Database/Control/README.md`
- Create: `Database/Control/001_ControlRegistry.sql`
- Create: registry schema version/checksum documentation alongside the script.
- Create: registry schema contract tests or SQL validation tests in the existing test structure.

**Interfaces:**
- Tables: `Companies`, `FinancialYears`, `OperationalDatabaseMappings`, `RecentCompanyContexts`, and `ControlSchemaVersion`.
- Enforce unique company code; unique FY identity within a company; unique mapping per Company + FY; foreign keys and appropriate indexes.
- Store server/instance and database identifiers separately from credentials; never persist plaintext passwords.

- [ ] **Step 1: Write failing schema-contract tests** for uniqueness, foreign keys, required columns, and schema version metadata.
- [ ] **Step 2: Run tests** and confirm the expected schema contract is absent.
- [ ] **Step 3: Write the idempotent registry schema script and documentation**. It must refuse unsafe partial/incompatible states rather than silently resetting data.
- [ ] **Step 4: Validate the script statically and run schema-contract tests** against a disposable/local test database only when available; do not target `AccountingPro_Test`.
- [ ] **Step 5: Commit** the registry schema source and tests. Publishing SQL source does not execute it.

### Task 3: Add SQL Server connection and registry persistence services

**Files:**
- Create: `src/AccountingPro.Infrastructure/AccountingPro.Infrastructure.csproj`
- Create: `src/AccountingPro.Infrastructure/Sql/SqlServerConnectionValidator.cs`
- Create: `src/AccountingPro.Infrastructure/Companies/SqlCompanyRepository.cs`
- Create: `src/AccountingPro.Infrastructure/Companies/SqlFinancialYearRepository.cs`
- Create: `src/AccountingPro.Infrastructure/Companies/SqlOperationalDatabaseMappingRepository.cs`
- Create: `src/AccountingPro.Infrastructure/Companies/SqlRecentCompanyContextRepository.cs`
- Create: `src/AccountingPro.App/Services/ControlRegistryBootstrapService.cs`
- Modify: WPF project references and dependency registration.

**Interfaces:**
- Repositories implement the domain/application contracts from Task 1.
- Connection validator returns structured success/failure with safe diagnostic categories; it must not return credentials in messages.
- Registry bootstrap service checks server/database/schema state and only offers an explicit, confirmed registry setup path. It must not touch operational databases.

- [ ] **Step 1: Write failing repository/service tests** using a disposable SQL Server test target or isolated test doubles for error paths.
- [ ] **Step 2: Run tests** and verify the expected behaviors fail.
- [ ] **Step 3: Implement registry repositories and connection validation** with parameterized SQL and cancellation/timeouts.
- [ ] **Step 4: Implement explicit Control registry bootstrap checks**; no implicit creation at app startup and no connection to `AccountingPro_Test` for writes.
- [ ] **Step 5: Run tests** including unavailable server, invalid credentials, missing database, and schema-version mismatch.
- [ ] **Step 6: Commit** the infrastructure services and tests.

### Task 4: Implement company and financial-year management workflows

**Files:**
- Create: `src/AccountingPro.App/ViewModels/CompanyManagementViewModel.cs`
- Create: `src/AccountingPro.App/ViewModels/FinancialYearManagementViewModel.cs`
- Create: `src/AccountingPro.App/Views/CompanyManagementWindow.xaml` and code-behind only for view wiring.
- Create: `src/AccountingPro.App/Views/FinancialYearManagementWindow.xaml` and code-behind only for view wiring.
- Modify: `DashboardWindow.xaml`, `DashboardWindow.xaml.cs`, and navigation registration.

**Interfaces:**
- Company workflow supports list/create/edit/activate/deactivate/select.
- Financial-year workflow supports list/create/select within the selected company.
- ViewModels call application services; no direct SQL in code-behind.

- [ ] **Step 1: Write failing ViewModel/workflow tests** for CRUD validation, inactive company/FY selection blocking, and duplicate handling.
- [ ] **Step 2: Run tests** and confirm they fail.
- [ ] **Step 3: Implement ViewModels and workflows** using repository interfaces.
- [ ] **Step 4: Build the WPF views** to match the existing UI-1 visual/navigation language.
- [ ] **Step 5: Run tests and build**; manually inspect the Dashboard → Company → FY flow.
- [ ] **Step 6: Commit** company/FY management.

### Task 5: Implement operational database mapping and safe readiness validation

**Files:**
- Create: `src/AccountingPro.App/ViewModels/OperationalDatabaseMappingViewModel.cs`
- Create: `src/AccountingPro.App/Views/OperationalDatabaseMappingWindow.xaml`
- Create: `src/AccountingPro.Infrastructure/Companies/OperationalDatabaseReadinessService.cs`
- Modify: company/FY selection workflow.

**Interfaces:**
- Configure one target mapping per Company + FY.
- Validate server reachability, permissions, database existence, and operational schema version/checksum state.
- Return readiness states such as Unconfigured, ConnectionFailed, DatabaseMissing, ExistingDatabaseUnverified, Ready, and MigrationBaselineUnavailable.

- [ ] **Step 1: Write failing tests** for invalid targets, missing database, existing database, wrong schema version, and successful readiness validation.
- [ ] **Step 2: Run tests** and confirm they fail.
- [ ] **Step 3: Implement mapping and readiness service** without executing migrations.
- [ ] **Step 4: Add the mapping UI** and preserve entered values when validation fails.
- [ ] **Step 5: Run tests/build** and verify an unready Company + FY cannot enter an accounting workspace.
- [ ] **Step 6: Commit** mapping and readiness validation.

### Task 6: Add explicit guarded operational database provisioning

**Files:**
- Create: `src/AccountingPro.Infrastructure/Provisioning/OperationalDatabaseProvisioner.cs`
- Create: `src/AccountingPro.App/ViewModels/DatabaseProvisioningViewModel.cs`
- Create: `src/AccountingPro.App/Views/DatabaseProvisioningWindow.xaml`
- Create: `Database/Operational/README.md`
- Modify: provisioning workflow only.

**Interfaces:**
- Provisioner accepts an explicit target and an approved migration manifest containing ordered scripts and checksums.
- It must refuse if the target database exists, the manifest is incomplete/unapproved, checksums differ, or prior migration state is inconsistent.
- The confirmation screen displays exact server/instance and database name before execution.
- The provisioner never targets `AccountingPro_Test` unless a separate explicit approval is recorded for that operation.

- [ ] **Step 1: Write failing tests** for existing database refusal, missing/unapproved manifest refusal, checksum mismatch, and successful disposable-database provisioning.
- [ ] **Step 2: Run tests** and confirm they fail.
- [ ] **Step 3: Implement the guarded provisioner** with transaction/cleanup behavior appropriate to SQL Server database creation and schema application.
- [ ] **Step 4: Add explicit confirmation UI** showing the exact target and irreversible nature of provisioning.
- [ ] **Step 5: Run tests** only against disposable/local targets; do not execute operational migrations against `AccountingPro_Test`.
- [ ] **Step 6: Commit** the guarded provisioning workflow.

### Task 7: Persist recent contexts and integrate the unchanged UI-1 session flow

**Files:**
- Create: `src/AccountingPro.App/Services/RecentCompanyContextService.cs`
- Modify: `PreviewSession.cs` or its successor context service, Dashboard, Company/FY selection, and workspace selection.
- Add focused tests under `tests/AccountingPro.Core.Tests/` and app workflow tests.

**Interfaces:**
- Recent contexts are persisted in the control registry and ordered by most recent use.
- UI-1's current-session default workspace remains scoped to the current user/company/FY context and is not silently changed into a global preference.
- Home retains active company/FY; Close Company clears active company/FY/workspace; Sign out clears the session.

- [ ] **Step 1: Write failing tests** for recent ordering, app-restart persistence, and the UI-1 Home/Close/Sign out invariants.
- [ ] **Step 2: Run tests** and confirm failures.
- [ ] **Step 3: Implement recent-context persistence and UI-1 integration**.
- [ ] **Step 4: Run all automated tests and WPF build**.
- [ ] **Step 5: Commit** the recent-context integration.

### Task 8: End-to-end verification and UI-2 acceptance handoff

**Files:**
- Create: `docs/superpowers/acceptance/2026-12-12-ui-2-company-management-verification.md`
- Update: `README.md` with setup/registry instructions after implementation is verified.

- [ ] **Step 1: Run all unit/integration tests** and record exact commands/results.
- [ ] **Step 2: Build the WPF application** in Release configuration and record exact output.
- [ ] **Step 3: Verify safety invariants**: no write to `AccountingPro_Test`, no implicit provisioning, no overwrite, no unapproved migration execution, no secret logging.
- [ ] **Step 4: Provide the user a Windows verification checklist** covering registry setup, company/FY CRUD, database mapping, connection failures, recent contexts, and UI-1 navigation.
- [ ] **Step 5: Wait for the user's computer verification and explicit acceptance** before locking UI-2 under GDR-002.

## Execution Notes

- Execute tasks in order because later tasks depend on earlier contracts and persistence interfaces.
- Stop and seek separate user approval if implementation requires changing the accepted UI-1 contract, modifying `AccountingPro_Test`, or applying any operational migration without an approved complete baseline.
- Do not claim end-to-end acceptance until the user confirms the Windows verification.
