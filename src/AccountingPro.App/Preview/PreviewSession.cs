namespace AccountingPro.App.Preview;

public sealed class PreviewSession
{
    private readonly Dictionary<(string UserId, string CompanyId, string FinancialYearId), string> _defaultWorkspaces = [];

    public string UserId { get; } = "DEMO-USER";
    public CompanyRecord? ActiveCompany { get; private set; }
    public FinancialYearRecord? ActiveFinancialYear { get; private set; }
    public string? ActiveWorkspace { get; private set; }

    public void SetActiveCompany(CompanyRecord company, FinancialYearRecord financialYear)
    {
        ActiveCompany = company;
        ActiveFinancialYear = financialYear;
        ActiveWorkspace = null;
    }

    public void SetWorkspace(string workspace) => ActiveWorkspace = ValidateWorkspace(workspace);

    public void SetDefaultWorkspace(string workspace)
    {
        if (ActiveCompany is null || ActiveFinancialYear is null)
            throw new InvalidOperationException("A company and financial year must be active first.");

        _defaultWorkspaces[(UserId, ActiveCompany.Id, ActiveFinancialYear.Id)] = ValidateWorkspace(workspace);
    }

    public string? GetDefaultWorkspace(CompanyRecord company, FinancialYearRecord financialYear) =>
        _defaultWorkspaces.TryGetValue((UserId, company.Id, financialYear.Id), out var workspace)
            ? workspace
            : null;

    public void CloseCompany()
    {
        ActiveCompany = null;
        ActiveFinancialYear = null;
        ActiveWorkspace = null;
    }

    public void SignOut()
    {
        CloseCompany();
        _defaultWorkspaces.Clear();
    }

    private static string ValidateWorkspace(string workspace) =>
        workspace is "MAGIC" or "PRIME" or "COUNTER"
            ? workspace
            : throw new ArgumentOutOfRangeException(nameof(workspace), "Unsupported workspace.");
}