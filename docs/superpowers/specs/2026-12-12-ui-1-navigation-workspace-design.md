# UI-1 Navigation and Workspace Selection Design

**Status:** Approved direction from the user's "ok proceed" to the proposed UI-1 navigation work.
**Repository:** ashkichha/AccountingPro
**Branch:** feature/ui-1-login-company-dashboard

## Intent
Extend the running WPF Login/Dashboard prototype into a testable navigation flow: Open Company, choose a company and financial year, choose a workspace when no default exists, enter a workspace shell, and return Home or Close Company with the specified session semantics.

## Approaches considered
1. **Prototype with in-memory sample data (selected):** implement screens and transitions without database access or persistence. This gives the user a runnable flow while protecting the existing AccountingPro_Test database and locked schema.
2. Connect directly to the existing database now: rejected for this increment because the UI-1 boundary explicitly forbids database/schema/data changes and the current authentication/company services are not established.
3. Build only static screen mockups: rejected because it would not verify navigation and session transitions.

## Scope
- Open Company opens a Company + Financial Year selection dialog/window.
- Use clearly labelled demo records held in memory; do not imply they are real company records.
- Continue opens a workspace selection screen with exactly MAGIC, PRIME, COUNTER.
- Allow a default workspace choice in the current in-memory preview session, scoped by demo user + company + financial year. Do not persist it across app restarts.
- Open a lightweight workspace shell displaying selected company, financial year, and workspace.
- Home returns to Dashboard while retaining the active company context.
- Close Company clears active company context and returns to Dashboard.
- Sign out returns to Login and clears the preview session.
- Add Save / Discard / Cancel unsaved-work guard only where a preview screen actually has editable unsaved state; do not invent a false dirty-state mechanism.
- Mark preview-only data and behavior visibly.

## Non-goals
- No SQL Server connection, schema/table/migration/procedure changes, or writes to AccountingPro_Test.
- No real authentication, company CRUD, user CRUD, permissions, backup/restore, or persistent default preference.
- No implementation of the three full accounting workspaces in this increment.
- No changes to the approved UI architecture v1.2 navigation semantics or workspace names.

## Constraints
- Keep WPF and the existing net10.0-windows project.
- Keep all work on feature/ui-1-login-company-dashboard; do not merge to main.
- Keep UI code separate from future business and persistence services.
- The three workspace names MAGIC, PRIME, COUNTER are the only workspace labels in the application.
- Computer-based Windows build/runtime verification remains the acceptance authority.

## Acceptance checks
- Dashboard Open Company opens the company/FY selection.
- Selection cannot continue without both a company and FY.
- Workspace selection offers only MAGIC, PRIME, COUNTER.
- First open prompts for workspace; a selected default is reused for the same demo user/company/FY during the running preview session only.
- Home returns to Dashboard and retains active company/FY.
- Close Company returns to Dashboard and clears active company/FY.
- Sign out returns to Login and clears preview session.
- No database access or schema/data change occurs.
