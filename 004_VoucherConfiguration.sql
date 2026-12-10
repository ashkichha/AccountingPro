/*
    AccountingPro - Operational Database
    Migration: 004_VoucherConfiguration.sql
    Status: PROPOSED / NOT PRODUCTION APPROVED
    Target: SQL Server 2016+

    Prerequisites:
      001_CoreMasters, 002_MasterExtensions and 003_TaxConfiguration
      must be applied in this Company-FY operational database.

    Confirmed business rules:
      - Voucher numbering resets by Financial Year.
      - Manual voucher numbering is enabled.
      - Cancelled voucher numbers are retained and never reused.
      - Draft save allocates the voucher number; posting does not allocate a new number.
      - Bill Sundry tax rules are effective-dated.

    DBA proposals:
      - Voucher type codes are stable system identifiers.
      - One series belongs to one voucher type.
      - Counter rows are scoped by SeriesId + FinancialYearKey.
      - Number allocation itself is implemented in a later controlled procedure;
        this migration only creates its configuration and counter storage.
      - Effective-date overlap is validated by the future maintenance procedure
        and by tax-rule lookup; a simple CHECK constraint cannot prevent overlaps.
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

IF DB_NAME() = N'master'
    THROW 51040, 'Run Migration 004 in the Company-FY operational database, not master.', 1;
GO

IF OBJECT_ID(N'dbo.AccountingProSchemaVersion', N'U') IS NULL
    THROW 51041, 'AccountingProSchemaVersion is missing. Apply Migration 001 first.', 1;
GO

IF NOT EXISTS (SELECT 1 FROM dbo.AccountingProSchemaVersion WHERE MigrationId = N'001_CoreMasters')
    THROW 51042, 'Migration 001_CoreMasters is not recorded as applied.', 1;
GO
IF NOT EXISTS (SELECT 1 FROM dbo.AccountingProSchemaVersion WHERE MigrationId = N'002_MasterExtensions')
    THROW 51043, 'Migration 002_MasterExtensions is not recorded as applied.', 1;
GO
IF NOT EXISTS (SELECT 1 FROM dbo.AccountingProSchemaVersion WHERE MigrationId = N'003_TaxConfiguration')
    THROW 51044, 'Migration 003_TaxConfiguration is not recorded as applied.', 1;
GO
IF EXISTS (SELECT 1 FROM dbo.AccountingProSchemaVersion WHERE MigrationId = N'004_VoucherConfiguration')
    THROW 51045, 'Migration 004_VoucherConfiguration has already been applied.', 1;
GO

BEGIN TRY
    BEGIN TRANSACTION;

    CREATE TABLE dbo.VoucherTypes
    (
        VoucherTypeId       INT IDENTITY(1,1) NOT NULL
            CONSTRAINT PK_VoucherTypes PRIMARY KEY,
        VoucherTypeCode     VARCHAR(30) NOT NULL,
        VoucherTypeName     NVARCHAR(100) NOT NULL,
        VoucherClass        VARCHAR(20) NOT NULL,
        AffectsAccounting   BIT NOT NULL CONSTRAINT DF_VoucherTypes_AffectsAccounting DEFAULT (1),
        AffectsInventory    BIT NOT NULL CONSTRAINT DF_VoucherTypes_AffectsInventory DEFAULT (0),
        RequiresParty       BIT NOT NULL CONSTRAINT DF_VoucherTypes_RequiresParty DEFAULT (0),
        IsSystem            BIT NOT NULL CONSTRAINT DF_VoucherTypes_IsSystem DEFAULT (1),
        IsActive            BIT NOT NULL CONSTRAINT DF_VoucherTypes_IsActive DEFAULT (1),
        DisplayOrder        SMALLINT NOT NULL,
        CreatedAtUtc        DATETIME2(0) NOT NULL
            CONSTRAINT DF_VoucherTypes_CreatedAtUtc DEFAULT SYSUTCDATETIME(),
        CONSTRAINT UQ_VoucherTypes_Code UNIQUE (VoucherTypeCode),
        CONSTRAINT CK_VoucherTypes_Class
            CHECK (VoucherClass IN ('SALES','PURCHASE','CREDIT_NOTE','DEBIT_NOTE',
                                    'RECEIPT','PAYMENT','JOURNAL','CONTRA',
                                    'MATERIAL','STOCK'))
    );

    CREATE TABLE dbo.VoucherSeries
    (
        SeriesId                INT IDENTITY(1,1) NOT NULL
            CONSTRAINT PK_VoucherSeries PRIMARY KEY,
        VoucherTypeId           INT NOT NULL,
        SeriesCode              NVARCHAR(30) NOT NULL,
        SeriesName              NVARCHAR(100) NOT NULL,
        Prefix                  NVARCHAR(30) NULL,
        Suffix                  NVARCHAR(30) NULL,
        NumberSeparator         NVARCHAR(5) NULL,
        StartingNumber          BIGINT NOT NULL
            CONSTRAINT DF_VoucherSeries_StartingNumber DEFAULT (1),
        NumberResetFrequency    VARCHAR(10) NOT NULL
            CONSTRAINT DF_VoucherSeries_ResetFrequency DEFAULT ('FY'),
        AllowManualNumbering    BIT NOT NULL
            CONSTRAINT DF_VoucherSeries_AllowManual DEFAULT (1),
        IsDefault               BIT NOT NULL
            CONSTRAINT DF_VoucherSeries_IsDefault DEFAULT (0),
        IsActive                BIT NOT NULL
            CONSTRAINT DF_VoucherSeries_IsActive DEFAULT (1),
        CreatedAtUtc            DATETIME2(0) NOT NULL
            CONSTRAINT DF_VoucherSeries_CreatedAtUtc DEFAULT SYSUTCDATETIME(),
        UpdatedAtUtc            DATETIME2(0) NULL,
        RowVer                  ROWVERSION NOT NULL,
        CONSTRAINT FK_VoucherSeries_VoucherTypes
            FOREIGN KEY (VoucherTypeId) REFERENCES dbo.VoucherTypes(VoucherTypeId),
        CONSTRAINT UQ_VoucherSeries_TypeCode UNIQUE (VoucherTypeId, SeriesCode),
        CONSTRAINT CK_VoucherSeries_StartingNumber CHECK (StartingNumber >= 1),
        CONSTRAINT CK_VoucherSeries_ResetFrequency CHECK (NumberResetFrequency = 'FY')
    );

    CREATE INDEX IX_VoucherSeries_TypeActive
        ON dbo.VoucherSeries(VoucherTypeId, IsActive)
        INCLUDE (SeriesCode, SeriesName, IsDefault, AllowManualNumbering);

    CREATE UNIQUE INDEX UX_VoucherSeries_OneActiveDefaultPerType
        ON dbo.VoucherSeries(VoucherTypeId)
        WHERE IsDefault = 1 AND IsActive = 1;

    CREATE TABLE dbo.VoucherSeriesCounters
    (
        SeriesCounterId     BIGINT IDENTITY(1,1) NOT NULL
            CONSTRAINT PK_VoucherSeriesCounters PRIMARY KEY,
        SeriesId            INT NOT NULL,
        FinancialYearKey    NVARCHAR(20) NOT NULL,
        LastNumber          BIGINT NOT NULL,
        UpdatedAtUtc        DATETIME2(0) NOT NULL
            CONSTRAINT DF_VoucherSeriesCounters_UpdatedAtUtc DEFAULT SYSUTCDATETIME(),
        RowVer              ROWVERSION NOT NULL,
        CONSTRAINT FK_VoucherSeriesCounters_Series
            FOREIGN KEY (SeriesId) REFERENCES dbo.VoucherSeries(SeriesId),
        CONSTRAINT UQ_VoucherSeriesCounters_SeriesFY
            UNIQUE (SeriesId, FinancialYearKey),
        CONSTRAINT CK_VoucherSeriesCounters_LastNumber CHECK (LastNumber >= 0),
        CONSTRAINT CK_VoucherSeriesCounters_FYKey CHECK (LEN(LTRIM(RTRIM(FinancialYearKey))) BETWEEN 4 AND 20)
    );

    CREATE TABLE dbo.SalePurchaseTypes
    (
        SalePurchaseTypeId  INT IDENTITY(1,1) NOT NULL
            CONSTRAINT PK_SalePurchaseTypes PRIMARY KEY,
        TypeCode            VARCHAR(30) NOT NULL,
        TypeName            NVARCHAR(100) NOT NULL,
        TransactionKind     VARCHAR(10) NOT NULL,
        SupplyType          VARCHAR(20) NOT NULL,
        IsTaxable           BIT NOT NULL CONSTRAINT DF_SalePurchaseTypes_IsTaxable DEFAULT (1),
        IsReverseCharge     BIT NOT NULL CONSTRAINT DF_SalePurchaseTypes_ReverseCharge DEFAULT (0),
        IsActive            BIT NOT NULL CONSTRAINT DF_SalePurchaseTypes_IsActive DEFAULT (1),
        CreatedAtUtc        DATETIME2(0) NOT NULL
            CONSTRAINT DF_SalePurchaseTypes_CreatedAtUtc DEFAULT SYSUTCDATETIME(),
        RowVer              ROWVERSION NOT NULL,
        CONSTRAINT UQ_SalePurchaseTypes_TypeCode UNIQUE (TypeCode),
        CONSTRAINT CK_SalePurchaseTypes_Kind CHECK (TransactionKind IN ('SALE','PURCHASE')),
        CONSTRAINT CK_SalePurchaseTypes_Supply CHECK
            (SupplyType IN ('INTRA_STATE','INTER_STATE','EXPORT','IMPORT','SEZ','OTHER'))
    );

    CREATE TABLE dbo.BillSundryMasters
    (
        BillSundryId        INT IDENTITY(1,1) NOT NULL
            CONSTRAINT PK_BillSundryMasters PRIMARY KEY,
        SundryCode          NVARCHAR(30) NOT NULL,
        SundryName          NVARCHAR(120) NOT NULL,
        CalculationMethod   VARCHAR(12) NOT NULL,
        DefaultRate         DECIMAL(19,4) NULL,
        DefaultAmount       DECIMAL(19,2) NULL,
        CalculationBase     VARCHAR(24) NOT NULL,
        IsDeduction         BIT NOT NULL CONSTRAINT DF_BillSundryMasters_IsDeduction DEFAULT (0),
        AffectsTaxableValue BIT NOT NULL CONSTRAINT DF_BillSundryMasters_AffectsTaxable DEFAULT (0),
        IsActive            BIT NOT NULL CONSTRAINT DF_BillSundryMasters_IsActive DEFAULT (1),
        CreatedAtUtc        DATETIME2(0) NOT NULL
            CONSTRAINT DF_BillSundryMasters_CreatedAtUtc DEFAULT SYSUTCDATETIME(),
        UpdatedAtUtc        DATETIME2(0) NULL,
        RowVer              ROWVERSION NOT NULL,
        CONSTRAINT UQ_BillSundryMasters_Code UNIQUE (SundryCode),
        CONSTRAINT CK_BillSundryMasters_Method CHECK (CalculationMethod IN ('FIXED','PERCENT')),
        CONSTRAINT CK_BillSundryMasters_Base CHECK
            (CalculationBase IN ('ITEM_TAXABLE','VOUCHER_TAXABLE','VOUCHER_GROSS','PREVIOUS_SUNDRIES')),
        CONSTRAINT CK_BillSundryMasters_DefaultRate CHECK (DefaultRate IS NULL OR DefaultRate >= 0),
        CONSTRAINT CK_BillSundryMasters_DefaultAmount CHECK (DefaultAmount IS NULL OR DefaultAmount >= 0),
        CONSTRAINT CK_BillSundryMasters_PercentRate CHECK
            (CalculationMethod <> 'PERCENT' OR DefaultRate IS NULL OR DefaultRate <= 100)
    );

    CREATE TABLE dbo.BillSundryTaxRules
    (
        BillSundryTaxRuleId BIGINT IDENTITY(1,1) NOT NULL
            CONSTRAINT PK_BillSundryTaxRules PRIMARY KEY,
        BillSundryId        INT NOT NULL,
        EffectiveFrom       DATE NOT NULL,
        EffectiveTo         DATE NULL,
        TaxTreatment        VARCHAR(15) NOT NULL,
        GstRate             DECIMAL(9,4) NOT NULL
            CONSTRAINT DF_BillSundryTaxRules_GstRate DEFAULT (0),
        CessRate            DECIMAL(9,4) NOT NULL
            CONSTRAINT DF_BillSundryTaxRules_CessRate DEFAULT (0),
        IsIncludedInTaxableValue BIT NOT NULL
            CONSTRAINT DF_BillSundryTaxRules_IncludedInTaxable DEFAULT (0),
        CreatedAtUtc        DATETIME2(0) NOT NULL
            CONSTRAINT DF_BillSundryTaxRules_CreatedAtUtc DEFAULT SYSUTCDATETIME(),
        CONSTRAINT FK_BillSundryTaxRules_BillSundry
            FOREIGN KEY (BillSundryId) REFERENCES dbo.BillSundryMasters(BillSundryId),
        CONSTRAINT CK_BillSundryTaxRules_Dates
            CHECK (EffectiveTo IS NULL OR EffectiveTo >= EffectiveFrom),
        CONSTRAINT CK_BillSundryTaxRules_Treatment
            CHECK (TaxTreatment IN ('TAXABLE','EXEMPT','NIL','NON_GST')),
        CONSTRAINT CK_BillSundryTaxRules_Rates
            CHECK (GstRate >= 0 AND CessRate >= 0),
        CONSTRAINT CK_BillSundryTaxRules_ZeroRateTreatment
            CHECK (TaxTreatment = 'TAXABLE' OR (GstRate = 0 AND CessRate = 0))
    );

    CREATE INDEX IX_BillSundryTaxRules_Lookup
        ON dbo.BillSundryTaxRules(BillSundryId, EffectiveFrom, EffectiveTo)
        INCLUDE (TaxTreatment, GstRate, CessRate, IsIncludedInTaxableValue);

    /* Seed stable system voucher types; users can configure series later. */
    INSERT INTO dbo.VoucherTypes
        (VoucherTypeCode, VoucherTypeName, VoucherClass, AffectsAccounting,
         AffectsInventory, RequiresParty, DisplayOrder)
    VALUES
        ('SALES',          N'Sales',          'SALES',       1, 1, 1, 10),
        ('PURCHASE',       N'Purchase',       'PURCHASE',    1, 1, 1, 20),
        ('CREDIT_NOTE',    N'Credit Note',    'CREDIT_NOTE', 1, 1, 1, 30),
        ('DEBIT_NOTE',     N'Debit Note',     'DEBIT_NOTE',  1, 1, 1, 40),
        ('RECEIPT',        N'Receipt',        'RECEIPT',     1, 0, 1, 50),
        ('PAYMENT',        N'Payment',        'PAYMENT',     1, 0, 1, 60),
        ('JOURNAL',        N'Journal',        'JOURNAL',     1, 0, 0, 70),
        ('CONTRA',         N'Contra',         'CONTRA',      1, 0, 0, 80),
        ('MATERIAL_ISSUE', N'Material Issue', 'MATERIAL',    0, 1, 0, 90),
        ('MATERIAL_RECEIPT',N'Material Receipt','MATERIAL',  0, 1, 0, 100),
        ('STOCK_JOURNAL',  N'Stock Journal',  'STOCK',       0, 1, 0, 110);

    /* Seed common sale/purchase classifications; actual GST treatment is configurable. */
    INSERT INTO dbo.SalePurchaseTypes
        (TypeCode, TypeName, TransactionKind, SupplyType, IsTaxable, IsReverseCharge)
    VALUES
        ('SALE_LOCAL',       N'Local Sale',       'SALE',     'INTRA_STATE', 1, 0),
        ('SALE_INTERSTATE',  N'Interstate Sale',  'SALE',     'INTER_STATE', 1, 0),
        ('SALE_EXPORT',      N'Export Sale',      'SALE',     'EXPORT',      1, 0),
        ('SALE_SEZ',         N'Sale to SEZ',      'SALE',     'SEZ',          1, 0),
        ('PURCHASE_LOCAL',   N'Local Purchase',   'PURCHASE', 'INTRA_STATE', 1, 0),
        ('PURCHASE_INTERSTATE',N'Interstate Purchase','PURCHASE','INTER_STATE',1,0),
        ('PURCHASE_IMPORT',  N'Import Purchase',  'PURCHASE', 'IMPORT',      1, 0),
        ('PURCHASE_SEZ',     N'Purchase from SEZ','PURCHASE', 'SEZ',          1, 0);

    INSERT INTO dbo.AccountingProSchemaVersion(MigrationId, Description)
    VALUES
        (N'004_VoucherConfiguration',
         N'Configure voucher types, FY numbering series, sale-purchase types and effective-dated bill sundry tax rules');

    COMMIT TRANSACTION;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0
        ROLLBACK TRANSACTION;
    THROW;
END CATCH;
GO

/* Post-migration verification */
SELECT MigrationId, Description, AppliedAtUtc, AppliedBy
FROM dbo.AccountingProSchemaVersion
WHERE MigrationId IN
(
    N'001_CoreMasters',
    N'002_MasterExtensions',
    N'003_TaxConfiguration',
    N'004_VoucherConfiguration'
)
ORDER BY MigrationId;
GO

SELECT VoucherTypeCode, VoucherTypeName, VoucherClass, IsActive
FROM dbo.VoucherTypes
ORDER BY DisplayOrder;
GO

SELECT
    t.name AS TableName,
    COUNT(c.column_id) AS ColumnCount
FROM sys.tables AS t
INNER JOIN sys.columns AS c ON c.object_id = t.object_id
WHERE t.name IN
(
    N'VoucherSeries',
    N'VoucherSeriesCounters',
    N'SalePurchaseTypes',
    N'BillSundryMasters',
    N'BillSundryTaxRules'
)
GROUP BY t.name
ORDER BY t.name;
GO
