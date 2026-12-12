using System.Windows;
using System.Windows.Controls;
using AccountingPro.App.Preview;

namespace AccountingPro.App;

public partial class CompanySelectionWindow : Window
{
    public CompanyRecord? SelectedCompany { get; private set; }
    public FinancialYearRecord? SelectedFinancialYear { get; private set; }

    public CompanySelectionWindow()
    {
        InitializeComponent();
        CompanyCombo.ItemsSource = PreviewCatalog.GetCompanies();
        CompanyCombo.SelectedIndex = 0;
    }

    private void CompanyCombo_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (CompanyCombo.SelectedItem is not CompanyRecord company) return;
        FinancialYearCombo.ItemsSource = PreviewCatalog.GetFinancialYears(company.Id);
        FinancialYearCombo.SelectedIndex = 0;
        CompanyInfoText.Text = $"GSTIN: {company.Gstin}\nState: {company.State}\n\nThese are fictional preview records. No company data is saved.";
    }

    private void Continue_Click(object sender, RoutedEventArgs e)
    {
        if (CompanyCombo.SelectedItem is not CompanyRecord company ||
            FinancialYearCombo.SelectedItem is not FinancialYearRecord financialYear)
        {
            MessageBox.Show(this, "Please select both a company and a financial year.", "Selection required",
                MessageBoxButton.OK, MessageBoxImage.Information);
            return;
        }

        SelectedCompany = company;
        SelectedFinancialYear = financialYear;
        DialogResult = true;
    }

    private void Cancel_Click(object sender, RoutedEventArgs e) => DialogResult = false;
}