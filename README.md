# AccountingPro

Windows desktop accounting application built with C# and WPF.

## Development baseline

- IDE: Visual Studio 2026
- Target framework: .NET 10 for Windows (WPF)
- UI architecture: Login → Company Management Dashboard → MAGIC / PRIME / COUNTER workspaces
- Database: existing SQL Server architecture; UI scaffold does not modify the database.

## Open and build

1. Install the **.NET desktop development** workload in Visual Studio 2026.
2. Ensure the .NET 10 SDK is installed.
3. Open `AccountingPro.sln`.
4. Set `AccountingPro.App` as the startup project.
5. Build the solution.
6. Run the application.

The current UI scaffold opens the Login screen. **Preview Company Dashboard** is a design-preview route only. Authentication, user management, company operations, persistence, and database connectivity are intentionally not implemented in this first UI scaffold.

## Project layout

- `src/AccountingPro.App`: WPF desktop application and initial screens.
- `docs/ui`: approved UI architecture and design scope.

All database schema and data changes require explicit approval.
