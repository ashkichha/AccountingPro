using System.Windows;
using AccountingPro.App.Preview;

namespace AccountingPro.App;

public partial class WorkspaceWindow : Window
{
    private readonly PreviewSession _session;

    public WorkspaceWindow(PreviewSession session)
    {
        InitializeComponent();
        _session = session;
        if (session.ActiveCompany is null || session.ActiveFinancialYear is null || session.ActiveWorkspace is null)
            throw new InvalidOperationException("An active company, financial year and workspace are required.");

        CompanyNameText.Text = session.ActiveCompany.Name;
        FinancialYearText.Text = $"Financial Year {session.ActiveFinancialYear.Label}";
        WorkspaceNameText.Text = session.ActiveWorkspace;
        ActiveContextText.Text = $"{session.ActiveCompany.Name}\nGSTIN: {session.ActiveCompany.Gstin}\nState: {session.ActiveCompany.State}\nFinancial Year: {session.ActiveFinancialYear.Label}\nWorkspace: {session.ActiveWorkspace}";
        Title = $"AccountingPro - {session.ActiveWorkspace}";
    }

    private void Home_Click(object sender, RoutedEventArgs e)
    {
        var dashboard = new DashboardWindow(_session);
        dashboard.Show();
        Close();
    }

    private void CloseCompany_Click(object sender, RoutedEventArgs e)
    {
        _session.CloseCompany();
        var dashboard = new DashboardWindow(_session);
        dashboard.Show();
        Close();
    }
}