using System.Windows;
using AccountingPro.App.Preview;

namespace AccountingPro.App;

public partial class LoginWindow : Window
{
    public LoginWindow()
    {
        InitializeComponent();
    }

    private void PreviewDashboard_Click(object sender, RoutedEventArgs e)
    {
        var dashboard = new DashboardWindow(new PreviewSession());
        dashboard.Show();
        Close();
    }
}