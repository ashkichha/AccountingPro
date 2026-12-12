using System.Windows;
using AccountingPro.App.Preview;

namespace AccountingPro.App;

public partial class WorkspaceSelectionWindow : Window
{
    private readonly PreviewSession _session;
    private readonly CompanyRecord _company;
    private readonly FinancialYearRecord _financialYear;

    public string? SelectedWorkspace { get; private set; }
    public bool SaveAsDefault => SaveDefaultCheck.IsChecked == true;

    public WorkspaceSelectionWindow(PreviewSession session, CompanyRecord company, FinancialYearRecord financialYear)
    {
        InitializeComponent();
        _session = session;
        _company = company;
        _financialYear = financialYear;
        CompanyContextText.Text = $"{company.Name}  ·  FY {financialYear.Label}";
        var preferred = session.GetDefaultWorkspace(company, financialYear);
        if (preferred is not null)
        {
            MagicRadio.IsChecked = preferred == "MAGIC";
            PrimeRadio.IsChecked = preferred == "PRIME";
            CounterRadio.IsChecked = preferred == "COUNTER";
            SaveDefaultCheck.IsChecked = true;
        }
    }

    private void Open_Click(object sender, RoutedEventArgs e)
    {
        SelectedWorkspace = MagicRadio.IsChecked == true ? "MAGIC" :
            PrimeRadio.IsChecked == true ? "PRIME" : "COUNTER";
        _session.SetWorkspace(SelectedWorkspace);
        if (SaveAsDefault) _session.SetDefaultWorkspace(SelectedWorkspace);
        DialogResult = true;
    }

    private void Cancel_Click(object sender, RoutedEventArgs e) => DialogResult = false;
}