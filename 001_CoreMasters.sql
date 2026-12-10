/*
    AccountingPro - Operational Database
    Migration: 001_CoreMasters.sql
    Status: PROPOSED / NOT PRODUCTION APPROVED
    Target: SQL Server 2016+ (uses standard T-SQL; test on the chosen SQL Server version)

    Scope:
      - Core account, unit, item, tax and warehouse master tables
      - Operational database is one Company + one Financial Year
      - Account/item codes are unique within this operational database

    Governance:
      - Run once per company-FY operational database.
      - Take a database backup before applying migrations to a non-empty database.
      - Do not edit an applied migration. Create a new numbered migration instead.
      - Later migrations add extensions, voucher configuration and transaction tables.

    Confirmed business rules reflected here:
      - Opening balances are separate from account masters.
      - Multiple bank details can be stored for an account.
      - Goods and Services are both supported as item types.
      - Multiple warehouses are supported.
      - Tax slabs are effective-dated; historical rates are retained.
      - Global unit conversions are supported; item-specific conversions are added later.

    DBA proposals (not explicit SRS requirements):
      - INT identity surrogate keys; NVARCHAR text; DECIMAL(19,4) quantities/rates;
        DECIMAL(19,2) monetary values; UTC DATETIME2 audit timestamps.
      - RowVer columns for optimistic concurrency on editable masters.
      - Soft deactivation via IsActive instead of deleting referenced masters.
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

BEGIN TRY
    BEGIN TRANSACTION;

    IF OBJECT_ID(N'dbo.AccountingProSchemaVersion', N'U') IS NULL
    BEGIN
        CREATE TABLE dbo.AccountingProSchemaVersion
        (
            MigrationId       NVARCHAR(100) NOT NULL CONSTRAINT PK_AccountingProSchemaVersion PRIMARY KEY,
            Description       NVARCHAR(300) NOT NULL,
            AppliedAtUtc      DATETIME2(0) NOT NULL CONSTRAINT DF_SchemaVersion_AppliedAtUtc DEFAULT SYSUTCDATETIME(),
            ScriptChecksum    VARBINARY(32) NULL,
            AppliedBy         NVARCHAR(128) NOT NULL CONSTRAINT DF_SchemaVersion_AppliedBy DEFAULT ORIGINAL_LOGIN()
        );
    END;

    IF EXISTS (SELECT 1 FROM dbo.AccountingProSchemaVersion WHERE MigrationId = N'001_CoreMasters')
        THROW 51001, 'Migration 001_CoreMasters has already been applied.', 1;

    CREATE TABLE dbo.AccountGroups
    (
        GroupId          INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_AccountGroups PRIMARY KEY,
        GroupCode        NVARCHAR(30) NOT NULL,
        GroupName        NVARCHAR(150) NOT NULL,
        Alias            NVARCHAR(100) NULL,
        ParentGroupId    INT NULL,
        PrimaryNature    VARCHAR(10) NOT NULL,
        IsPrimary        BIT NOT NULL CONSTRAINT DF_AccountGroups_IsPrimary DEFAULT (0),
        IsSystemGroup    BIT NOT NULL CONSTRAINT DF_AccountGroups_IsSystemGroup DEFAULT (0),
        IsActive         BIT NOT NULL CONSTRAINT DF_AccountGroups_IsActive DEFAULT (1),
        CreatedAtUtc     DATETIME2(0) NOT NULL CONSTRAINT DF_AccountGroups_CreatedAtUtc DEFAULT SYSUTCDATETIME(),
        UpdatedAtUtc     DATETIME2(0) NULL,
        RowVer           ROWVERSION NOT NULL,
        CONSTRAINT UQ_AccountGroups_GroupCode UNIQUE (GroupCode),
        CONSTRAINT FK_AccountGroups_Parent FOREIGN KEY (ParentGroupId) REFERENCES dbo.AccountGroups(GroupId),
        CONSTRAINT CK_AccountGroups_PrimaryNature CHECK (PrimaryNature IN ('ASSET','LIABILITY','INCOME','EXPENSE')),
        CONSTRAINT CK_AccountGroups_NoSelfParent CHECK (ParentGroupId IS NULL OR ParentGroupId <> GroupId)
    );

    CREATE INDEX IX_AccountGroups_ParentGroupId ON dbo.AccountGroups(ParentGroupId);

    CREATE TABLE dbo.Accounts
    (
        AccountId             INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_Accounts PRIMARY KEY,
        AccountCode           NVARCHAR(40) NOT NULL,
        AccountName           NVARCHAR(200) NOT NULL,
        Alias                 NVARCHAR(100) NULL,
        GroupId               INT NOT NULL,
        AccountType           VARCHAR(15) NOT NULL CONSTRAINT DF_Accounts_AccountType DEFAULT ('GENERAL'),
        DealerType            VARCHAR(20) NULL,
        GSTIN                 VARCHAR(15) NULL,
        PAN                   VARCHAR(10) NULL,
        StateCode             CHAR(2) NULL,
        AddressLine1          NVARCHAR(200) NULL,
        AddressLine2          NVARCHAR(200) NULL,
        City                  NVARCHAR(100) NULL,
        District              NVARCHAR(100) NULL,
        PinCode               VARCHAR(10) NULL,
        Station               NVARCHAR(100) NULL,
        Mobile                VARCHAR(20) NULL,
        WhatsApp              VARCHAR(20) NULL,
        Email                 NVARCHAR(254) NULL,
        TransportName         NVARCHAR(150) NULL,
        DistanceKm            DECIMAL(10,2) NULL,
        BillByBillEnabled     BIT NOT NULL CONSTRAINT DF_Accounts_BillByBill DEFAULT (0),
        CreditLimit           DECIMAL(19,2) NULL,
        CreditDays            INT NULL,
        IsSystemAccount       BIT NOT NULL CONSTRAINT DF_Accounts_IsSystem DEFAULT (0),
        IsActive              BIT NOT NULL CONSTRAINT DF_Accounts_IsActive DEFAULT (1),
        CreatedAtUtc          DATETIME2(0) NOT NULL CONSTRAINT DF_Accounts_CreatedAtUtc DEFAULT SYSUTCDATETIME(),
        UpdatedAtUtc          DATETIME2(0) NULL,
        RowVer                ROWVERSION NOT NULL,
        CONSTRAINT UQ_Accounts_AccountCode UNIQUE (AccountCode),
        CONSTRAINT FK_Accounts_AccountGroups FOREIGN KEY (GroupId) REFERENCES dbo.AccountGroups(GroupId),
        CONSTRAINT CK_Accounts_AccountType CHECK (AccountType IN ('GENERAL','CUSTOMER','SUPPLIER','CASH','BANK')),
        CONSTRAINT CK_Accounts_DistanceKm CHECK (DistanceKm IS NULL OR DistanceKm >= 0),
        CONSTRAINT CK_Accounts_CreditLimit CHECK (CreditLimit IS NULL OR CreditLimit >= 0),
        CONSTRAINT CK_Accounts_CreditDays CHECK (CreditDays IS NULL OR CreditDays >= 0),
        CONSTRAINT CK_Accounts_GSTIN_Length CHECK (GSTIN IS NULL OR LEN(GSTIN) = 15),
        CONSTRAINT CK_Accounts_PAN_Length CHECK (PAN IS NULL OR LEN(PAN) = 10)
    );

    CREATE INDEX IX_Accounts_Name ON dbo.Accounts(AccountName);
    CREATE INDEX IX_Accounts_GroupId ON dbo.Accounts(GroupId);
    CREATE INDEX IX_Accounts_GSTIN ON dbo.Accounts(GSTIN) WHERE GSTIN IS NOT NULL;

    CREATE TABLE dbo.AccountOpeningBalances
    (
        OpeningBalanceId   BIGINT IDENTITY(1,1) NOT NULL CONSTRAINT PK_AccountOpeningBalances PRIMARY KEY,
        AccountId          INT NOT NULL,
        OpeningDate        DATE NOT NULL,
        DrCr               CHAR(1) NOT NULL,
        Amount             DECIMAL(19,2) NOT NULL,
        Narration          NVARCHAR(500) NULL,
        CreatedAtUtc       DATETIME2(0) NOT NULL CONSTRAINT DF_AccountOpeningBalances_CreatedAtUtc DEFAULT SYSUTCDATETIME(),
        CONSTRAINT FK_AccountOpeningBalances_Accounts FOREIGN KEY (AccountId) REFERENCES dbo.Accounts(AccountId),
        CONSTRAINT UQ_AccountOpeningBalances_Account UNIQUE (AccountId),
        CONSTRAINT CK_AccountOpeningBalances_DrCr CHECK (DrCr IN ('D','C')),
        CONSTRAINT CK_AccountOpeningBalances_Amount CHECK (Amount >= 0)
    );

    CREATE TABLE dbo.AccountBankDetails
    (
        BankDetailId       BIGINT IDENTITY(1,1) NOT NULL CONSTRAINT PK_AccountBankDetails PRIMARY KEY,
        AccountId          INT NOT NULL,
        BankName           NVARCHAR(150) NOT NULL,
        BranchName         NVARCHAR(150) NULL,
        AccountHolderName  NVARCHAR(200) NULL,
        AccountNumber      NVARCHAR(50) NOT NULL,
        IFSCCode           VARCHAR(11) NULL,
        MICRCode           VARCHAR(9) NULL,
        IsDefault          BIT NOT NULL CONSTRAINT DF_AccountBankDetails_IsDefault DEFAULT (0),
        IsActive           BIT NOT NULL CONSTRAINT DF_AccountBankDetails_IsActive DEFAULT (1),
        CreatedAtUtc       DATETIME2(0) NOT NULL CONSTRAINT DF_AccountBankDetails_CreatedAtUtc DEFAULT SYSUTCDATETIME(),
        RowVer             ROWVERSION NOT NULL,
        CONSTRAINT FK_AccountBankDetails_Accounts FOREIGN KEY (AccountId) REFERENCES dbo.Accounts(AccountId)
    );

    CREATE INDEX IX_AccountBankDetails_AccountId ON dbo.AccountBankDetails(AccountId);
    CREATE UNIQUE INDEX UX_AccountBankDetails_DefaultPerAccount
        ON dbo.AccountBankDetails(AccountId) WHERE IsDefault = 1 AND IsActive = 1;

    CREATE TABLE dbo.Units
    (
        UnitId             INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_Units PRIMARY KEY,
        UnitCode           NVARCHAR(20) NOT NULL,
        UnitName           NVARCHAR(100) NOT NULL,
        UQC                VARCHAR(10) NULL,
        DecimalPlaces      TINYINT NOT NULL CONSTRAINT DF_Units_DecimalPlaces DEFAULT (2),
        IsActive           BIT NOT NULL CONSTRAINT DF_Units_IsActive DEFAULT (1),
        CreatedAtUtc       DATETIME2(0) NOT NULL CONSTRAINT DF_Units_CreatedAtUtc DEFAULT SYSUTCDATETIME(),
        RowVer             ROWVERSION NOT NULL,
        CONSTRAINT UQ_Units_UnitCode UNIQUE (UnitCode),
        CONSTRAINT CK_Units_DecimalPlaces CHECK (DecimalPlaces BETWEEN 0 AND 6)
    );

    CREATE TABLE dbo.UnitConversions
    (
        UnitConversionId   BIGINT IDENTITY(1,1) NOT NULL CONSTRAINT PK_UnitConversions PRIMARY KEY,
        FromUnitId         INT NOT NULL,
        ToUnitId           INT NOT NULL,
        ConversionFactor   DECIMAL(19,8) NOT NULL,
        IsActive           BIT NOT NULL CONSTRAINT DF_UnitConversions_IsActive DEFAULT (1),
        CreatedAtUtc       DATETIME2(0) NOT NULL CONSTRAINT DF_UnitConversions_CreatedAtUtc DEFAULT SYSUTCDATETIME(),
        CONSTRAINT FK_UnitConversions_FromUnit FOREIGN KEY (FromUnitId) REFERENCES dbo.Units(UnitId),
        CONSTRAINT FK_UnitConversions_ToUnit FOREIGN KEY (ToUnitId) REFERENCES dbo.Units(UnitId),
        CONSTRAINT UQ_UnitConversions_Pair UNIQUE (FromUnitId, ToUnitId),
        CONSTRAINT CK_UnitConversions_PositiveFactor CHECK (ConversionFactor > 0),
        CONSTRAINT CK_UnitConversions_DifferentUnits CHECK (FromUnitId <> ToUnitId)
    );

    CREATE TABLE dbo.ItemGroups
    (
        ItemGroupId        INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_ItemGroups PRIMARY KEY,
        GroupCode          NVARCHAR(30) NOT NULL,
        GroupName          NVARCHAR(150) NOT NULL,
        ParentGroupId      INT NULL,
        DefaultHsnSacCode  VARCHAR(10) NULL,
        IsActive           BIT NOT NULL CONSTRAINT DF_ItemGroups_IsActive DEFAULT (1),
        CreatedAtUtc       DATETIME2(0) NOT NULL CONSTRAINT DF_ItemGroups_CreatedAtUtc DEFAULT SYSUTCDATETIME(),
        UpdatedAtUtc       DATETIME2(0) NULL,
        RowVer             ROWVERSION NOT NULL,
        CONSTRAINT UQ_ItemGroups_GroupCode UNIQUE (GroupCode),
        CONSTRAINT FK_ItemGroups_Parent FOREIGN KEY (ParentGroupId) REFERENCES dbo.ItemGroups(ItemGroupId),
        CONSTRAINT CK_ItemGroups_NoSelfParent CHECK (ParentGroupId IS NULL OR ParentGroupId <> ItemGroupId)
    );

    CREATE INDEX IX_ItemGroups_ParentGroupId ON dbo.ItemGroups(ParentGroupId);

    CREATE TABLE dbo.TaxCategories
    (
        TaxCategoryId      INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_TaxCategories PRIMARY KEY,
        TaxCategoryCode    NVARCHAR(30) NOT NULL,
        TaxCategoryName    NVARCHAR(150) NOT NULL,
        TaxType            VARCHAR(15) NOT NULL,
        TaxOnMrp           BIT NOT NULL CONSTRAINT DF_TaxCategories_TaxOnMrp DEFAULT (0),
        PriceBasedTax      BIT NOT NULL CONSTRAINT DF_TaxCategories_PriceBasedTax DEFAULT (0),
        IsActive           BIT NOT NULL CONSTRAINT DF_TaxCategories_IsActive DEFAULT (1),
        CreatedAtUtc       DATETIME2(0) NOT NULL CONSTRAINT DF_TaxCategories_CreatedAtUtc DEFAULT SYSUTCDATETIME(),
        RowVer             ROWVERSION NOT NULL,
        CONSTRAINT UQ_TaxCategories_Code UNIQUE (TaxCategoryCode),
        CONSTRAINT CK_TaxCategories_TaxType CHECK (TaxType IN ('GST','EXEMPT','NIL','NON_GST','COMPOSITE'))
    );

    CREATE TABLE dbo.TaxCategorySlabs
    (
        TaxSlabId          BIGINT IDENTITY(1,1) NOT NULL CONSTRAINT PK_TaxCategorySlabs PRIMARY KEY,
        TaxCategoryId      INT NOT NULL,
        EffectiveFrom      DATE NOT NULL,
        EffectiveTo        DATE NULL,
        ThresholdAmount    DECIMAL(19,2) NOT NULL CONSTRAINT DF_TaxCategorySlabs_Threshold DEFAULT (0),
        GstRate            DECIMAL(9,4) NOT NULL CONSTRAINT DF_TaxCategorySlabs_GstRate DEFAULT (0),
        CessRate           DECIMAL(9,4) NOT NULL CONSTRAINT DF_TaxCategorySlabs_CessRate DEFAULT (0),
        CreatedAtUtc       DATETIME2(0) NOT NULL CONSTRAINT DF_TaxCategorySlabs_CreatedAtUtc DEFAULT SYSUTCDATETIME(),
        CONSTRAINT FK_TaxCategorySlabs_TaxCategories FOREIGN KEY (TaxCategoryId) REFERENCES dbo.TaxCategories(TaxCategoryId),
        CONSTRAINT CK_TaxCategorySlabs_Dates CHECK (EffectiveTo IS NULL OR EffectiveTo >= EffectiveFrom),
        CONSTRAINT CK_TaxCategorySlabs_Threshold CHECK (ThresholdAmount >= 0),
        CONSTRAINT CK_TaxCategorySlabs_Rates CHECK (GstRate >= 0 AND CessRate >= 0)
    );

    CREATE INDEX IX_TaxCategorySlabs_Lookup
        ON dbo.TaxCategorySlabs(TaxCategoryId, EffectiveFrom, EffectiveTo)
        INCLUDE (ThresholdAmount, GstRate, CessRate);

    CREATE TABLE dbo.Items
    (
        ItemId               INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_Items PRIMARY KEY,
        ItemCode             NVARCHAR(40) NOT NULL,
        ItemName             NVARCHAR(200) NOT NULL,
        Alias                NVARCHAR(100) NULL,
        ItemType             VARCHAR(10) NOT NULL,
        ItemGroupId          INT NULL,
        UnitId               INT NOT NULL,
        TaxCategoryId        INT NULL,
        HsnSacCode           VARCHAR(10) NULL,
        SalePrice            DECIMAL(19,4) NULL,
        PurchasePrice        DECIMAL(19,4) NULL,
        MRP                  DECIMAL(19,4) NULL,
        MinSalePrice         DECIMAL(19,4) NULL,
        SaleDiscountPct      DECIMAL(9,4) NULL,
        TaxInclusiveSale     BIT NOT NULL CONSTRAINT DF_Items_TaxInclusiveSale DEFAULT (0),
        DontMaintainStock    BIT NOT NULL CONSTRAINT DF_Items_DontMaintainStock DEFAULT (0),
        CriticalLevelQty     DECIMAL(19,4) NULL,
        IsActive             BIT NOT NULL CONSTRAINT DF_Items_IsActive DEFAULT (1),
        CreatedAtUtc         DATETIME2(0) NOT NULL CONSTRAINT DF_Items_CreatedAtUtc DEFAULT SYSUTCDATETIME(),
        UpdatedAtUtc         DATETIME2(0) NULL,
        RowVer               ROWVERSION NOT NULL,
        CONSTRAINT UQ_Items_ItemCode UNIQUE (ItemCode),
        CONSTRAINT FK_Items_ItemGroups FOREIGN KEY (ItemGroupId) REFERENCES dbo.ItemGroups(ItemGroupId),
        CONSTRAINT FK_Items_Units FOREIGN KEY (UnitId) REFERENCES dbo.Units(UnitId),
        CONSTRAINT FK_Items_TaxCategories FOREIGN KEY (TaxCategoryId) REFERENCES dbo.TaxCategories(TaxCategoryId),
        CONSTRAINT CK_Items_ItemType CHECK (ItemType IN ('GOODS','SERVICE')),
        CONSTRAINT CK_Items_Prices CHECK
            ((SalePrice IS NULL OR SalePrice >= 0) AND
             (PurchasePrice IS NULL OR PurchasePrice >= 0) AND
             (MRP IS NULL OR MRP >= 0) AND
             (MinSalePrice IS NULL OR MinSalePrice >= 0)),
        CONSTRAINT CK_Items_Discount CHECK (SaleDiscountPct IS NULL OR SaleDiscountPct BETWEEN 0 AND 100),
        CONSTRAINT CK_Items_CriticalLevel CHECK (CriticalLevelQty IS NULL OR CriticalLevelQty >= 0),
        CONSTRAINT CK_Items_ServiceStock CHECK (ItemType <> 'SERVICE' OR DontMaintainStock = 1)
    );

    CREATE INDEX IX_Items_Name ON dbo.Items(ItemName);
    CREATE INDEX IX_Items_ItemGroupId ON dbo.Items(ItemGroupId);
    CREATE INDEX IX_Items_TaxCategoryId ON dbo.Items(TaxCategoryId);

    CREATE TABLE dbo.Warehouses
    (
        WarehouseId       INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_Warehouses PRIMARY KEY,
        WarehouseCode     NVARCHAR(30) NOT NULL,
        WarehouseName     NVARCHAR(150) NOT NULL,
        AddressLine1      NVARCHAR(200) NULL,
        AddressLine2      NVARCHAR(200) NULL,
        City              NVARCHAR(100) NULL,
        StateCode         CHAR(2) NULL,
        PinCode           VARCHAR(10) NULL,
        IsDefault         BIT NOT NULL CONSTRAINT DF_Warehouses_IsDefault DEFAULT (0),
        IsActive          BIT NOT NULL CONSTRAINT DF_Warehouses_IsActive DEFAULT (1),
        CreatedAtUtc      DATETIME2(0) NOT NULL CONSTRAINT DF_Warehouses_CreatedAtUtc DEFAULT SYSUTCDATETIME(),
        RowVer            ROWVERSION NOT NULL,
        CONSTRAINT UQ_Warehouses_WarehouseCode UNIQUE (WarehouseCode)
    );

    CREATE UNIQUE INDEX UX_Warehouses_OneActiveDefault
        ON dbo.Warehouses(IsDefault) WHERE IsDefault = 1 AND IsActive = 1;

    INSERT INTO dbo.AccountingProSchemaVersion(MigrationId, Description)
    VALUES (N'001_CoreMasters', N'Create core operational account, item, tax, unit and warehouse masters');

    COMMIT TRANSACTION;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;
GO
