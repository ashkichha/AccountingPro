/*
 AccountingPro Operational DB - Migration 006_VoucherTransactions.sql
 PROPOSED / NOT PRODUCTION APPROVED | SQL Server 2016+
 Prerequisites: migrations 001 through 005.
 Confirmed: draft save separate from posting; number allocated on first draft save;
 posting does not renumber; corrections by reversal; line-level rounding;
 FIFO inventory; negative stock blocked; cancelled numbers retained.
 This migration creates tables only. Procedures and enforcement are later work.
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO
IF DB_NAME() = N'master'
    THROW 51060, 'Run in the Company-FY operational database, not master.', 1;
GO
IF OBJECT_ID(N'dbo.AccountingProSchemaVersion',N'U') IS NULL
    THROW 51061, 'Schema version table missing; apply Migration 001.', 1;
GO
IF NOT EXISTS (SELECT 1 FROM dbo.AccountingProSchemaVersion WHERE MigrationId=N'001_CoreMasters')
 OR NOT EXISTS (SELECT 1 FROM dbo.AccountingProSchemaVersion WHERE MigrationId=N'002_MasterExtensions')
 OR NOT EXISTS (SELECT 1 FROM dbo.AccountingProSchemaVersion WHERE MigrationId=N'003_TaxConfiguration')
 OR NOT EXISTS (SELECT 1 FROM dbo.AccountingProSchemaVersion WHERE MigrationId=N'004_VoucherConfiguration')
 OR NOT EXISTS (SELECT 1 FROM dbo.AccountingProSchemaVersion WHERE MigrationId=N'005_StockEngine')
    THROW 51062, 'Migrations 001-005 must all be applied first.', 1;
GO
IF EXISTS (SELECT 1 FROM dbo.AccountingProSchemaVersion WHERE MigrationId=N'006_VoucherTransactions')
    THROW 51063, 'Migration 006 is already applied.', 1;
GO
IF OBJECT_ID(N'dbo.Accounts',N'U') IS NULL OR OBJECT_ID(N'dbo.Items',N'U') IS NULL
 OR OBJECT_ID(N'dbo.Units',N'U') IS NULL OR OBJECT_ID(N'dbo.Warehouses',N'U') IS NULL
 OR OBJECT_ID(N'dbo.VoucherTypes',N'U') IS NULL OR OBJECT_ID(N'dbo.VoucherSeries',N'U') IS NULL
 OR OBJECT_ID(N'dbo.SalePurchaseTypes',N'U') IS NULL OR OBJECT_ID(N'dbo.BillSundryMasters',N'U') IS NULL
 OR OBJECT_ID(N'dbo.StockLedger',N'U') IS NULL
    THROW 51064, 'A required master/configuration/stock table is missing.', 1;
GO
BEGIN TRY
 BEGIN TRANSACTION;

 CREATE TABLE dbo.Vouchers
 (
  VoucherId BIGINT IDENTITY(1,1) NOT NULL CONSTRAINT PK_Vouchers PRIMARY KEY,
  VoucherTypeId INT NOT NULL,
  SeriesId INT NOT NULL,
  FinancialYearKey NVARCHAR(20) NOT NULL,
  VoucherNo NVARCHAR(80) NOT NULL,
  VoucherNumberNumeric BIGINT NULL,
  VoucherDate DATE NOT NULL,
  DocumentDate DATE NULL,
  DueDate DATE NULL,
  VoucherStatus VARCHAR(12) NOT NULL CONSTRAINT DF_Vouchers_Status DEFAULT('DRAFT'),
  PartyAccountId INT NULL,
  SalePurchaseTypeId INT NULL,
  PlaceOfSupplyStateCode CHAR(2) NULL,
  IsReverseCharge BIT NOT NULL CONSTRAINT DF_Vouchers_ReverseCharge DEFAULT(0),
  CurrencyCode CHAR(3) NOT NULL CONSTRAINT DF_Vouchers_Currency DEFAULT('INR'),
  ExchangeRate DECIMAL(19,8) NOT NULL CONSTRAINT DF_Vouchers_ExchangeRate DEFAULT(1),
  LineSubTotal DECIMAL(19,2) NOT NULL CONSTRAINT DF_Vouchers_LineSubTotal DEFAULT(0),
  DiscountTotal DECIMAL(19,2) NOT NULL CONSTRAINT DF_Vouchers_DiscountTotal DEFAULT(0),
  TaxableTotal DECIMAL(19,2) NOT NULL CONSTRAINT DF_Vouchers_TaxableTotal DEFAULT(0),
  CgstTotal DECIMAL(19,2) NOT NULL CONSTRAINT DF_Vouchers_CgstTotal DEFAULT(0),
  SgstTotal DECIMAL(19,2) NOT NULL CONSTRAINT DF_Vouchers_SgstTotal DEFAULT(0),
  IgstTotal DECIMAL(19,2) NOT NULL CONSTRAINT DF_Vouchers_IgstTotal DEFAULT(0),
  CessTotal DECIMAL(19,2) NOT NULL CONSTRAINT DF_Vouchers_CessTotal DEFAULT(0),
  BillSundryTotal DECIMAL(19,2) NOT NULL CONSTRAINT DF_Vouchers_BillSundryTotal DEFAULT(0),
  RoundOff DECIMAL(19,2) NOT NULL CONSTRAINT DF_Vouchers_RoundOff DEFAULT(0),
  GrandTotal DECIMAL(19,2) NOT NULL CONSTRAINT DF_Vouchers_GrandTotal DEFAULT(0),
  Narration NVARCHAR(1000) NULL,
  InternalNotes NVARCHAR(1000) NULL,
  CreatedAtUtc DATETIME2(0) NOT NULL CONSTRAINT DF_Vouchers_CreatedAtUtc DEFAULT SYSUTCDATETIME(),
  CreatedBy NVARCHAR(128) NOT NULL CONSTRAINT DF_Vouchers_CreatedBy DEFAULT ORIGINAL_LOGIN(),
  UpdatedAtUtc DATETIME2(0) NULL,
  UpdatedBy NVARCHAR(128) NULL,
  PostedAtUtc DATETIME2(0) NULL,
  PostedBy NVARCHAR(128) NULL,
  CancelledAtUtc DATETIME2(0) NULL,
  CancelledBy NVARCHAR(128) NULL,
  CancellationReason NVARCHAR(500) NULL,
  RowVer ROWVERSION NOT NULL,
  CONSTRAINT FK_Vouchers_Type FOREIGN KEY(VoucherTypeId) REFERENCES dbo.VoucherTypes(VoucherTypeId),
  CONSTRAINT FK_Vouchers_Series FOREIGN KEY(SeriesId) REFERENCES dbo.VoucherSeries(SeriesId),
  CONSTRAINT FK_Vouchers_Party FOREIGN KEY(PartyAccountId) REFERENCES dbo.Accounts(AccountId),
  CONSTRAINT FK_Vouchers_SalePurchaseType FOREIGN KEY(SalePurchaseTypeId) REFERENCES dbo.SalePurchaseTypes(SalePurchaseTypeId),
  CONSTRAINT CK_Vouchers_Status CHECK(VoucherStatus IN('DRAFT','POSTED','CANCELLED')),
  CONSTRAINT CK_Vouchers_DueDate CHECK(DueDate IS NULL OR DueDate>=VoucherDate),
  CONSTRAINT CK_Vouchers_ExchangeRate CHECK(ExchangeRate>0),
  CONSTRAINT CK_Vouchers_Totals CHECK(LineSubTotal>=0 AND DiscountTotal>=0 AND TaxableTotal>=0 AND CgstTotal>=0 AND SgstTotal>=0 AND IgstTotal>=0 AND CessTotal>=0 AND BillSundryTotal>=0 AND GrandTotal>=0),
  CONSTRAINT CK_Vouchers_PostedMeta CHECK(VoucherStatus<>'POSTED' OR (PostedAtUtc IS NOT NULL AND PostedBy IS NOT NULL)),
  CONSTRAINT CK_Vouchers_CancelledMeta CHECK(VoucherStatus<>'CANCELLED' OR (CancelledAtUtc IS NOT NULL AND CancelledBy IS NOT NULL AND NULLIF(LTRIM(RTRIM(CancellationReason)),N'') IS NOT NULL))
 );
 CREATE UNIQUE INDEX UX_Vouchers_NumberIdentity ON dbo.Vouchers(VoucherTypeId,SeriesId,FinancialYearKey,VoucherNo);
 CREATE INDEX IX_Vouchers_DateTypeStatus ON dbo.Vouchers(VoucherDate,VoucherTypeId,VoucherStatus) INCLUDE(VoucherNo,PartyAccountId,GrandTotal);
 CREATE INDEX IX_Vouchers_PartyDate ON dbo.Vouchers(PartyAccountId,VoucherDate) INCLUDE(VoucherNo,VoucherStatus,GrandTotal) WHERE PartyAccountId IS NOT NULL;

 CREATE TABLE dbo.VoucherItems
 (
  VoucherItemId BIGINT IDENTITY(1,1) NOT NULL CONSTRAINT PK_VoucherItems PRIMARY KEY,
  VoucherId BIGINT NOT NULL, [LineNo] INT NOT NULL, ItemId INT NOT NULL,
  WarehouseId INT NULL, UnitId INT NOT NULL, Description NVARCHAR(300) NULL,
  HsnSacCode NVARCHAR(20) NULL, Quantity DECIMAL(19,4) NOT NULL,
  UnitConversionFactor DECIMAL(19,8) NOT NULL CONSTRAINT DF_VoucherItems_Conversion DEFAULT(1),
  BaseQuantity DECIMAL(19,4) NOT NULL, UnitPrice DECIMAL(19,4) NOT NULL,
  GrossAmount DECIMAL(19,2) NOT NULL, DiscountPercent DECIMAL(9,4) NOT NULL CONSTRAINT DF_VoucherItems_DiscountPct DEFAULT(0),
  DiscountAmount DECIMAL(19,2) NOT NULL CONSTRAINT DF_VoucherItems_DiscountAmt DEFAULT(0),
  TaxableValue DECIMAL(19,2) NOT NULL, TaxCategoryId INT NULL, AppliedTaxSlabId BIGINT NULL,
  AppliedGstRate DECIMAL(9,4) NOT NULL CONSTRAINT DF_VoucherItems_GstRate DEFAULT(0),
  AppliedCessRate DECIMAL(9,4) NOT NULL CONSTRAINT DF_VoucherItems_CessRate DEFAULT(0),
  CgstRate DECIMAL(9,4) NOT NULL CONSTRAINT DF_VoucherItems_CgstRate DEFAULT(0),
  SgstRate DECIMAL(9,4) NOT NULL CONSTRAINT DF_VoucherItems_SgstRate DEFAULT(0),
  IgstRate DECIMAL(9,4) NOT NULL CONSTRAINT DF_VoucherItems_IgstRate DEFAULT(0),
  CessAmount DECIMAL(19,2) NOT NULL CONSTRAINT DF_VoucherItems_CessAmt DEFAULT(0),
  CgstAmount DECIMAL(19,2) NOT NULL CONSTRAINT DF_VoucherItems_CgstAmt DEFAULT(0),
  SgstAmount DECIMAL(19,2) NOT NULL CONSTRAINT DF_VoucherItems_SgstAmt DEFAULT(0),
  IgstAmount DECIMAL(19,2) NOT NULL CONSTRAINT DF_VoucherItems_IgstAmt DEFAULT(0),
  LineTotal DECIMAL(19,2) NOT NULL, IsService BIT NOT NULL CONSTRAINT DF_VoucherItems_IsService DEFAULT(0),
  CreatedAtUtc DATETIME2(0) NOT NULL CONSTRAINT DF_VoucherItems_CreatedAtUtc DEFAULT SYSUTCDATETIME(),
  CONSTRAINT FK_VoucherItems_Voucher FOREIGN KEY(VoucherId) REFERENCES dbo.Vouchers(VoucherId),
  CONSTRAINT FK_VoucherItems_Item FOREIGN KEY(ItemId) REFERENCES dbo.Items(ItemId),
  CONSTRAINT FK_VoucherItems_Warehouse FOREIGN KEY(WarehouseId) REFERENCES dbo.Warehouses(WarehouseId),
  CONSTRAINT FK_VoucherItems_Unit FOREIGN KEY(UnitId) REFERENCES dbo.Units(UnitId),
  CONSTRAINT FK_VoucherItems_TaxCategory FOREIGN KEY(TaxCategoryId) REFERENCES dbo.TaxCategories(TaxCategoryId),
  CONSTRAINT FK_VoucherItems_TaxSlab FOREIGN KEY(AppliedTaxSlabId) REFERENCES dbo.TaxCategorySlabs(TaxSlabId),
  CONSTRAINT UQ_VoucherItems_VoucherLine UNIQUE(VoucherId,[LineNo]),
  CONSTRAINT CK_VoucherItems_LineNo CHECK([LineNo]>0),
  CONSTRAINT CK_VoucherItems_Qty CHECK(Quantity>0 AND BaseQuantity>0 AND UnitConversionFactor>0),
  CONSTRAINT CK_VoucherItems_Amounts CHECK(UnitPrice>=0 AND GrossAmount>=0 AND DiscountAmount>=0 AND TaxableValue>=0 AND LineTotal>=0),
  CONSTRAINT CK_VoucherItems_Discount CHECK(DiscountPercent BETWEEN 0 AND 100),
  CONSTRAINT CK_VoucherItems_TaxRates CHECK(AppliedGstRate>=0 AND AppliedCessRate>=0 AND CgstRate>=0 AND SgstRate>=0 AND IgstRate>=0),
  CONSTRAINT CK_VoucherItems_TaxAmounts CHECK(CessAmount>=0 AND CgstAmount>=0 AND SgstAmount>=0 AND IgstAmount>=0)
 );
 CREATE INDEX IX_VoucherItems_ItemVoucher ON dbo.VoucherItems(ItemId,VoucherId) INCLUDE(WarehouseId,Quantity,BaseQuantity,TaxableValue,LineTotal);

 CREATE TABLE dbo.VoucherBillSundries
 (
  VoucherBillSundryId BIGINT IDENTITY(1,1) NOT NULL CONSTRAINT PK_VoucherBillSundries PRIMARY KEY,
  VoucherId BIGINT NOT NULL, [LineNo] INT NOT NULL, BillSundryId INT NOT NULL,
  SundryNameSnapshot NVARCHAR(120) NOT NULL, CalculationMethod VARCHAR(12) NOT NULL,
  CalculationBase VARCHAR(24) NOT NULL, Rate DECIMAL(19,4) NULL,
  Amount DECIMAL(19,2) NOT NULL, IsDeduction BIT NOT NULL, AffectsTaxableValue BIT NOT NULL,
  TaxTreatment VARCHAR(15) NOT NULL,
  AppliedGstRate DECIMAL(9,4) NOT NULL CONSTRAINT DF_VoucherBillSundries_GstRate DEFAULT(0),
  AppliedCessRate DECIMAL(9,4) NOT NULL CONSTRAINT DF_VoucherBillSundries_CessRate DEFAULT(0),
  TaxableValue DECIMAL(19,2) NOT NULL CONSTRAINT DF_VoucherBillSundries_Taxable DEFAULT(0),
  CgstAmount DECIMAL(19,2) NOT NULL CONSTRAINT DF_VoucherBillSundries_Cgst DEFAULT(0),
  SgstAmount DECIMAL(19,2) NOT NULL CONSTRAINT DF_VoucherBillSundries_Sgst DEFAULT(0),
  IgstAmount DECIMAL(19,2) NOT NULL CONSTRAINT DF_VoucherBillSundries_Igst DEFAULT(0),
  CessAmount DECIMAL(19,2) NOT NULL CONSTRAINT DF_VoucherBillSundries_Cess DEFAULT(0),
  LineTotal DECIMAL(19,2) NOT NULL,
  CreatedAtUtc DATETIME2(0) NOT NULL CONSTRAINT DF_VoucherBillSundries_CreatedAtUtc DEFAULT SYSUTCDATETIME(),
  CONSTRAINT FK_VoucherBillSundries_Voucher FOREIGN KEY(VoucherId) REFERENCES dbo.Vouchers(VoucherId),
  CONSTRAINT FK_VoucherBillSundries_Master FOREIGN KEY(BillSundryId) REFERENCES dbo.BillSundryMasters(BillSundryId),
  CONSTRAINT UQ_VoucherBillSundries_VoucherLine UNIQUE(VoucherId,[LineNo]),
  CONSTRAINT CK_VoucherBillSundries_LineNo CHECK([LineNo]>0),
  CONSTRAINT CK_VoucherBillSundries_Method CHECK(CalculationMethod IN('FIXED','PERCENT')),
  CONSTRAINT CK_VoucherBillSundries_Treatment CHECK(TaxTreatment IN('TAXABLE','EXEMPT','NIL','NON_GST')),
  CONSTRAINT CK_VoucherBillSundries_Amounts CHECK(Amount>=0 AND TaxableValue>=0 AND CgstAmount>=0 AND SgstAmount>=0 AND IgstAmount>=0 AND CessAmount>=0 AND LineTotal>=0)
 );

 CREATE TABLE dbo.VoucherAccountingEntries
 (
  VoucherAccountingEntryId BIGINT IDENTITY(1,1) NOT NULL CONSTRAINT PK_VoucherAccountingEntries PRIMARY KEY,
  VoucherId BIGINT NOT NULL, [LineNo] INT NOT NULL, AccountId INT NOT NULL,
  EntrySide CHAR(1) NOT NULL, Amount DECIMAL(19,2) NOT NULL, Narration NVARCHAR(300) NULL,
  CreatedAtUtc DATETIME2(0) NOT NULL CONSTRAINT DF_VoucherAccountingEntries_CreatedAtUtc DEFAULT SYSUTCDATETIME(),
  CONSTRAINT FK_VoucherAccountingEntries_Voucher FOREIGN KEY(VoucherId) REFERENCES dbo.Vouchers(VoucherId),
  CONSTRAINT FK_VoucherAccountingEntries_Account FOREIGN KEY(AccountId) REFERENCES dbo.Accounts(AccountId),
  CONSTRAINT UQ_VoucherAccountingEntries_VoucherLine UNIQUE(VoucherId,[LineNo]),
  CONSTRAINT CK_VoucherAccountingEntries_LineNo CHECK([LineNo]>0),
  CONSTRAINT CK_VoucherAccountingEntries_Side CHECK(EntrySide IN('D','C')),
  CONSTRAINT CK_VoucherAccountingEntries_Amount CHECK(Amount>0)
 );
 CREATE INDEX IX_VoucherAccountingEntries_AccountVoucher ON dbo.VoucherAccountingEntries(AccountId,VoucherId) INCLUDE(EntrySide,Amount);

 CREATE TABLE dbo.VoucherTransportDetails
 (
  VoucherTransportDetailId BIGINT IDENTITY(1,1) NOT NULL CONSTRAINT PK_VoucherTransportDetails PRIMARY KEY,
  VoucherId BIGINT NOT NULL, TransporterName NVARCHAR(150) NULL, TransporterGstin VARCHAR(15) NULL,
  TransporterDocumentNo NVARCHAR(50) NULL, TransporterDocumentDate DATE NULL,
  VehicleNumber NVARCHAR(20) NULL, DistanceKm DECIMAL(10,2) NULL,
  EWayBillNumber NVARCHAR(20) NULL, EWayBillDate DATETIME2(0) NULL,
  Irn NVARCHAR(100) NULL, AckNumber NVARCHAR(50) NULL, AckDate DATETIME2(0) NULL,
  CreatedAtUtc DATETIME2(0) NOT NULL CONSTRAINT DF_VoucherTransportDetails_CreatedAtUtc DEFAULT SYSUTCDATETIME(),
  UpdatedAtUtc DATETIME2(0) NULL,
  CONSTRAINT FK_VoucherTransportDetails_Voucher FOREIGN KEY(VoucherId) REFERENCES dbo.Vouchers(VoucherId),
  CONSTRAINT UQ_VoucherTransportDetails_Voucher UNIQUE(VoucherId),
  CONSTRAINT CK_VoucherTransportDetails_Distance CHECK(DistanceKm IS NULL OR DistanceKm>=0)
 );

 /* SourceDocumentId = Vouchers.VoucherId; SourceLineId = VoucherItems.VoucherItemId. */
 ALTER TABLE dbo.StockLedger WITH CHECK ADD CONSTRAINT FK_StockLedger_SourceVoucher
  FOREIGN KEY(SourceDocumentId) REFERENCES dbo.Vouchers(VoucherId);
 ALTER TABLE dbo.StockLedger WITH CHECK ADD CONSTRAINT FK_StockLedger_SourceVoucherItem
  FOREIGN KEY(SourceLineId) REFERENCES dbo.VoucherItems(VoucherItemId);

 INSERT INTO dbo.AccountingProSchemaVersion(MigrationId,Description)
 VALUES(N'006_VoucherTransactions',
        N'Create voucher headers, item and sundry lines, accounting entries, transport details and stock source links');

 COMMIT TRANSACTION;
END TRY
BEGIN CATCH
 IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
 THROW;
END CATCH;
GO

/* Verification */
SELECT MigrationId,Description,AppliedAtUtc,AppliedBy
FROM dbo.AccountingProSchemaVersion
WHERE MigrationId IN(N'001_CoreMasters',N'002_MasterExtensions',N'003_TaxConfiguration',
                     N'004_VoucherConfiguration',N'005_StockEngine',N'006_VoucherTransactions')
ORDER BY MigrationId;
GO
SELECT t.name AS TableName,COUNT(c.column_id) AS ColumnCount
FROM sys.tables t JOIN sys.columns c ON c.object_id=t.object_id
WHERE t.name IN(N'Vouchers',N'VoucherItems',N'VoucherBillSundries',
                N'VoucherAccountingEntries',N'VoucherTransportDetails')
GROUP BY t.name ORDER BY t.name;
GO
SELECT (SELECT COUNT(*) FROM dbo.Vouchers) AS VoucherRows,
       (SELECT COUNT(*) FROM dbo.VoucherItems) AS VoucherItemRows,
       (SELECT COUNT(*) FROM dbo.VoucherBillSundries) AS VoucherBillSundryRows,
       (SELECT COUNT(*) FROM dbo.VoucherAccountingEntries) AS VoucherAccountingEntryRows,
       (SELECT COUNT(*) FROM dbo.VoucherTransportDetails) AS VoucherTransportDetailRows;
GO
