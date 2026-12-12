namespace AccountingPro.App.Preview;

public static class PreviewCatalog
{
    private static readonly IReadOnlyList<CompanyRecord> Companies =
    [
        new("COMP-DEMO-001", "Aarav Traders (Demo)", "09ABCDE1234F1Z5", "Uttar Pradesh"),
        new("COMP-DEMO-002", "Himalaya Distributors (Demo)", "05ABCDE1234F1Z2", "Uttarakhand"),
        new("COMP-DEMO-003", "Northstar Services (Demo)", "09PQRSX6789L1Z8", "Uttar Pradesh")
    ];

    private static readonly IReadOnlyList<FinancialYearRecord> FinancialYears =
    [
        new("FY-2026-27", "2026–27", new DateOnly(2026, 4, 1), new DateOnly(2027, 3, 31)),
        new("FY-2025-26", "2025–26", new DateOnly(2025, 4, 1), new DateOnly(2026, 3, 31)),
        new("FY-2024-25", "2024–25", new DateOnly(2024, 4, 1), new DateOnly(2025, 3, 31))
    ];

    public static IReadOnlyList<CompanyRecord> GetCompanies() => Companies;

    public static IReadOnlyList<FinancialYearRecord> GetFinancialYears(string companyId) =>
        Companies.Any(company => company.Id == companyId) ? FinancialYears : [];
}