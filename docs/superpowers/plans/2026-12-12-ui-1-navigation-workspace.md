# UI-1 Navigation and Workspace Selection Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a runnable, clearly marked in-memory preview of company/FY selection, workspace selection, and workspace session navigation.

**Architecture:** Keep the existing WPF app and introduce small window/view-model-free preview services for session state and in-memory demo data. Windows receive the shared preview session and use it to enforce Home, Close Company, and Sign out semantics without touching SQL Server.

**Tech Stack:** C#, WPF, .NET 10 for Windows.

**Spec:** `docs/superpowers/specs/2026-12-12-ui-1-navigation-workspace-design.md`

## Global Constraints
- Target framework remains `net10.0-windows`.
- No SQL Server connection, schema, migration, stored procedure, or data changes.
- All preview data is in memory and visibly labelled as preview/demo.
- Workspace labels are exactly MAGIC, PRIME, and COUNTER.
- Work only on `feature/ui-1-login-company-dashboard`; do not merge to main.

## Review Focus
- No company or FY selected: Continue must be disabled or validation shown.
- User changes company/FY: default preference must not leak across keys.
- Home: active company/FY must remain available on Dashboard.
- Close Company: active company/FY must be cleared.
- Sign out: preview session and active company context must be cleared.

---

### Task 1: Preview session and demo catalog

**Files:**
- Create: `src/AccountingPro.App/Preview/CompanyRecord.cs`
- Create: `src/AccountingPro.App/Preview/FinancialYearRecord.cs`
- Create: `src/AccountingPro.App/Preview/PreviewCatalog.cs`
- Create: `src/AccountingPro.App/Preview/PreviewSession.cs`

**Interfaces:**
- `PreviewCatalog.GetCompanies(): IReadOnlyList<CompanyRecord>`
- `PreviewCatalog.GetFinancialYears(string companyId): IReadOnlyList<FinancialYearRecord>`
- `PreviewSession` exposes active company, FY, workspace; `SetActiveCompany`, `SetWorkspace`, `SetDefaultWorkspace`, `GetDefaultWorkspace`, `CloseCompany`, and `SignOut`.
- Default preference key is the tuple (demo user ID, company ID, FY ID); memory-only.

- [ ] Add a small testable catalog with clearly fictional demo company records and FY choices.
- [ ] Add preview-session methods and key-scoped in-memory defaults.
- [ ] Verify the preference for one company/FY does not affect another company/FY.

### Task 2: Company and financial-year selection

**Files:**
- Create: `src/AccountingPro.App/CompanySelectionWindow.xaml`
- Create: `src/AccountingPro.App/CompanySelectionWindow.xaml.cs`
- Modify: `src/AccountingPro.App/DashboardWindow.xaml`
- Modify: `src/AccountingPro.App/DashboardWindow.xaml.cs`

**Interfaces:**
- Window receives `PreviewSession`.
- Successful selection returns the selected `CompanyRecord` and `FinancialYearRecord`; cancellation leaves session unchanged.

- [ ] Wire Dashboard Open Company to open the selection window.
- [ ] Display demo companies and company-specific financial years.
- [ ] Prevent continuation until both selections are valid.
- [ ] On Continue, set the active company/FY in the preview session and route to workspace selection or the valid session default.

### Task 3: Workspace selection and default preference

**Files:**
- Create: `src/AccountingPro.App/WorkspaceSelectionWindow.xaml`
- Create: `src/AccountingPro.App/WorkspaceSelectionWindow.xaml.cs`

**Interfaces:**
- Window receives `PreviewSession`, selected company, and selected FY.
- Workspace choices are exactly `MAGIC`, `PRIME`, `COUNTER`.

- [ ] Display the three workspace choices and a checkbox to use the selection as default for this user/company/FY.
- [ ] Reuse a valid in-memory default for the same tuple during the current app run.
- [ ] Save selected workspace to the preview session and open the workspace shell.

### Task 4: Workspace shell and session navigation

**Files:**
- Create: `src/AccountingPro.App/WorkspaceWindow.xaml`
- Create: `src/AccountingPro.App/WorkspaceWindow.xaml.cs`
- Modify: `src/AccountingPro.App/DashboardWindow.xaml`
- Modify: `src/AccountingPro.App/DashboardWindow.xaml.cs`
- Modify: `src/AccountingPro.App/LoginWindow.xaml.cs`
- Modify: `src/AccountingPro.App/App.xaml.cs` only if required for shared preview-session lifetime.

**Interfaces:**
- Workspace window receives the shared `PreviewSession`.
- Home closes workspace window and returns to Dashboard without clearing active company/FY.
- Close Company clears active company/FY/workspace and returns to Dashboard.
- Sign out clears preview session and returns to Login.

- [ ] Display active company, FY, and workspace in the shell.
- [ ] Implement Home and Close Company with distinct semantics.
- [ ] Ensure Sign out clears session state.
- [ ] Keep placeholder workspace content visibly marked as preview.

### Task 5: Review and verification

**Files:**
- Review all files above; update README only if run instructions change.

- [ ] Review all acceptance checks in the design spec.
- [ ] Confirm no SQL/data layer or database files were introduced.
- [ ] Run a Windows build and runtime test on the user's PC; record any failures before claiming acceptance.
