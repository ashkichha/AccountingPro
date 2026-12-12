using System.Windows;

namespace AccountingPro.App;

public partial class LoginWindow : Window
{
    public LoginWindow()
    {
        InitializeComponent();
    }

    private void PreviewDashboard_Click(object sender, RoutedEventArgs e)
    {
        var dashboard = new DashboardWindow();
        dashboard.Show();
        Close();
    }
}
