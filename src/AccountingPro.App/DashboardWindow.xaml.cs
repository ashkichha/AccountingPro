using System.Windows;
using AccountingPro.App.Preview;

namespace AccountingPro.App;

public partial class DashboardWindow : Window
{
    private readonly PreviewSession _session;

    public DashboardWindow(PreviewSession session)
    {
        InitializeComponent();
        _session = session;
    }

    private void OpenCompany_Click(object sender, RoutedEventArgs e)
    {
        var selection = new CompanySelectionWindow { Owner = this };
        if (selection.ShowDialog() != true ||
            selection.SelectedCompany is null ||
            selection.SelectedFinancialYear is null)
            return;

        var company = selection.SelectedCompany;
        var financialYear = selection.SelectedFinancialYear;
        var preferredWorkspace = _session.GetDefaultWorkspace(company, financialYear);

        if (preferredWorkspace is not null)
        {
            _session.SetActiveCompany(company, financialYear);
            _session.SetWorkspace(preferredWorkspace);
            OpenWorkspace();
            return;
        }

        var workspaceSelection = new WorkspaceSelectionWindow(_session, company, financialYear) { Owner = this };
        if (workspaceSelection.ShowDialog() != true || workspaceSelection.SelectedWorkspace is null)
            return;

        _session.SetActiveCompany(company, financialYear);
        _session.SetWorkspace(workspaceSelection.SelectedWorkspace);
        // Store the preference only after the company context is active.
        if (workspaceSelection.SaveAsDefault)
            _session.SetDefaultWorkspace(workspaceSelection.SelectedWorkspace);

        OpenWorkspace();
    }

    private void OpenWorkspace()
    {
        var workspace = new WorkspaceWindow(_session);
        workspace.Show();
        Close();
    }

    private void SignOut_Click(object sender, RoutedEventArgs e)
    {
        _session.SignOut();
        var login = new LoginWindow();
        login.Show();
        Close();
    }
}