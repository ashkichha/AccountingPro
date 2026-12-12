# AccountingPro UI Architecture v1.2
## UI-1: Login and Company Management Dashboard

**Status:** Approved baseline for UI-1 planning and implementation  
**Platform:** C# / WPF / Windows Desktop  
**Repository:** ashkichha/AccountingPro  
**Branch:** feature/ui-1-login-company-dashboard  
**Database safety:** No database schema, migration, stored procedure, or data changes are in scope.

---

## 1. Product-level navigation

AccountingPro starts with an authentication screen. After successful authentication, the user enters the Company Management Dashboard. The dashboard is the central control area for user administration and company administration.

A company must be opened before entering an accounting workspace. Once a company is open, the user selects one of the three first-party workspaces:

- **MAGIC**
- **PRIME**
- **COUNTER**

These are the only workspace names shown anywhere in the application UI, menus, dialogs, settings, and user-facing help. Competitor names and logos must not appear in the application.

The three workspaces share the same AccountingPro database, business rules, accounting services, authorization rules, and company context. Their presentation, navigation, and interaction patterns are separate.

## 2. Application flow

1. Launch AccountingPro.
2. Show Login.
3. Authenticate the user.
4. Open Company Management Dashboard.
5. User may manage users, companies, housekeeping, favourites, or help.
6. User chooses Open Company.
7. Resolve the user's saved default workspace for the selected company and financial year:
   - If a valid default exists, open that workspace directly.
   - Otherwise show workspace selection: MAGIC, PRIME, COUNTER.
8. Enter the selected workspace.
9. From a workspace:
   - **Home** returns to the dashboard while keeping the company session open.
   - **Close Company** closes the active company session and returns to the dashboard.
10. Switching workspace from Home must preserve the active company context and must not close the company.

## 3. Login screen requirements

- Modern, clean Windows desktop login screen.
- Username and password fields with clear validation.
- Sign-in action and visible authentication feedback.
- Password must never be stored or logged in plain text.
- Remember-me behavior, if implemented, must not persist a raw password.
- Failed login must not reveal whether the username or password alone was incorrect.
- Login and authorization are real application services, not decorative UI-only controls.
- No company is implicitly opened merely by logging in.

## 4. Company Management Dashboard

The dashboard is the post-login landing page and central control center.

### Company Management
- Create Company
- Open Company
- Edit Company
- Delete Company (permission-gated and confirmation-protected)
- Financial Year Management
- Company Configuration
- Backup and Restore
- Company Data Management / location information
- Recent Companies

### User Management
- Create User
- Edit User
- Deactivate / Delete User (permission-gated; preserve audit requirements)
- User Roles and Permissions
- Password Management / Reset
- User Activity Log
- Audit Trail
- User-wise Access Control

### Top menu bar
The dashboard has a persistent modern top menu bar inspired by the supplied reference screenshot:
- **User** — profile, user administration, roles/permissions, password and activity options, subject to authorization.
- **Favourites** — user-specific quick links.
- **Housekeeping** — permitted maintenance and data utilities.
- **Help** — help centre, keyboard shortcuts, support and About.

The top bar also provides the AccountingPro home/brand area and relevant dashboard-level controls. Menus must be permission-aware.

### Main dashboard workspace
- Company actions and recent companies are easy to discover.
- User management is directly accessible.
- Company and user management are clearly separated into navigation groups or dashboard cards.
- Dashboard content is responsive to common desktop resolutions and Windows scaling.
- Avoid excessive decoration; prioritize readable labels, compact information density, and keyboard access.

## 5. Workspace selection and default preference

When opening a company, the application resolves the default workspace using the tuple:

**User ID + Company ID + Financial Year ID**

- First open, or no saved preference: prompt for MAGIC / PRIME / COUNTER.
- Offer a clearly labelled option to set the selected workspace as the default for this user, company, and financial year.
- If a default is saved and remains available/authorized, subsequent opens enter it directly.
- The user can change the default later from an appropriate preference/settings screen.
- If the saved workspace is unavailable or access is revoked, fall back to workspace selection with a clear explanation.
- The preference is per user; one user's choice must not silently change another user's default.
- The preference is not an accounting transaction and must not alter posted accounting data.

## 6. Workspace session behavior

- Only one active company context per application session unless multi-company operation is explicitly designed and approved later.
- Home: return to dashboard; retain active company and financial-year context.
- Close Company: close active company context; return to dashboard.
- Before leaving a screen or closing a company, detect unsaved changes and ask the user to Save, Discard, or Cancel.
- Workspace switch: retain active company context; warn about unsaved work.
- Logout: clear authenticated session and active company context according to security policy.
- Authorization must be enforced in services as well as hidden/disabled UI controls.

## 7. Visual and interaction direction

The supplied BUSY MAGIC screenshots are the primary visual reference for the MAGIC workspace. The specific screenshot provided for the Super User screen establishes these observable elements for the broader application shell:
- thin top application menu bar;
- compact left navigation area;
- light neutral workspace background;
- restrained blue primary actions;
- clear form labels and wide input controls;
- modern typography, icons, and toggle controls;
- strong use of available desktop width.

The Company Management Dashboard and Login must use the same modern visual language, adapted to their own purpose. Do not copy the old/classic accounting interface.

Exact pixel measurements, typography tokens, icon set, spacing scale, and component states will be finalized from the full screenshot inventory during UI-1 design specification.

## 8. Architecture boundaries

- WPF presentation layer must not contain accounting business rules.
- Login, authorization, company session, workspace preference, and navigation should be exposed through explicit application services.
- The three workspaces must consume shared application/domain services.
- Avoid coupling workspace selection to database schema design.
- Do not introduce database tables or migrations for preferences until the existing database and application persistence strategy are reviewed and the user explicitly approves any required schema change.
- Do not execute migrations, stored procedures, or data writes against AccountingPro_Test as part of UI-1.

## 9. UI-1 acceptance checklist

- [ ] Application launches into Login.
- [ ] Valid credentials lead to the Company Management Dashboard.
- [ ] Invalid credentials show safe, understandable feedback.
- [ ] Dashboard exposes Company Management and User Management.
- [ ] Top menu contains User, Favourites, Housekeeping, and Help.
- [ ] Menus and actions respect user permissions.
- [ ] Open Company leads to the correct company/financial-year context.
- [ ] First open without a saved preference offers MAGIC, PRIME, and COUNTER.
- [ ] Default workspace preference is scoped to user + company + financial year.
- [ ] Subsequent open enters the saved workspace directly when valid.
- [ ] Home returns to dashboard without closing the company.
- [ ] Close Company closes the active company context and returns to dashboard.
- [ ] Unsaved changes are protected by confirmation.
- [ ] No competitor names or logos appear in application UI.
- [ ] No database schema/data changes occur in UI-1 without explicit approval.
- [ ] Build and runtime behavior are verified on the user's Windows PC before phase acceptance.

## 10. UI-1 delivery sequence

1. Inspect the existing repository and identify the actual WPF solution, target framework, current startup path, and any existing UI code.
2. Inventory the supplied screenshots and map them to screens/components.
3. Produce the UI-1 screen specification and design tokens.
4. Review and approve the implementation plan.
5. Implement Login and Dashboard in an isolated feature branch.
6. Add automated tests for navigation, authentication states, workspace preference resolution, and company session transitions where the current architecture permits.
7. Build and run on Windows; record evidence and unresolved issues.
8. Request user acceptance before merging or locking UI-1.

---

## Change control

This document records the approved UI architecture. Any change to the locked navigation flow, workspace names, default preference scope, or Home/Close Company semantics requires explicit user approval. This document does not authorize database changes or changes to previously locked database architecture.
