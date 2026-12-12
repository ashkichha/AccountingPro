# UI-1 Navigation and Workspace Selection — Accepted Baseline

**Project:** AccountingPro  
**Accepted by user:** 2026-12-12  
**Branch:** `feature/ui-1-login-company-dashboard`  
**Governing rule:** GDR-002 — Phase Lock & Controlled Change Policy

## Acceptance statement

The user explicitly confirmed that the UI-1 navigation and workspace flow is looking good and approved locking it and proceeding. This document records that acceptance and establishes the implemented UI-1 behavior as the baseline for subsequent work.

## Locked scope

- Login preview route opens the Company Management Dashboard.
- Dashboard Open Company opens Company and Financial Year selection.
- Both a company and financial year are required to continue.
- Workspace choices are exactly MAGIC, PRIME, and COUNTER.
- A default workspace can be remembered in memory for the current preview session, scoped to the demo user + company + financial year.
- The workspace shell displays the active company, financial year, and workspace.
- Home returns to Dashboard while retaining the active company and financial year.
- Close Company clears the active company, financial year, and workspace, then returns to Dashboard.
- Sign out clears the preview session and returns to Login.
- Demo records and preview-only behavior remain visibly identified as such.

## Locked technical boundaries

- WPF application targeting `net10.0-windows`.
- All work remains on `feature/ui-1-login-company-dashboard` unless the user explicitly approves a branch change.
- `main` is not modified or merged as part of this acceptance.
- UI-1 remains an in-memory preview; it does not establish real authentication, company persistence, user management, permissions, or accounting workspace functionality.
- No SQL Server connection, schema, migration, stored procedure, or `AccountingPro_Test` data changes are included in UI-1.

## Verification and acceptance authority

The user has confirmed that the implemented flow looks good on their computer. The user's computer-based verification is the acceptance authority. This record does not claim an independently executed build or test run by the assistant.

## Change control

Under GDR-002, the accepted UI-1 scope, behavior, interfaces, and boundaries are locked. Any change to this baseline requires explicit user approval, a documented reason and impact assessment, and controlled revision of the accepted baseline. Later phases must build on this baseline rather than silently changing it.
