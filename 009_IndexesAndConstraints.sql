/*
 AccountingPro Operational Database - Migration 009_IndexesAndConstraints.sql
 Status: PROPOSED / NOT PRODUCTION APPROVED
 Target: SQL Server 2016+

 Prerequisites: migrations 001 through 008 must be applied.
 Purpose:
   - Add workload-oriented indexes not already supplied by earlier migrations.
   - Verify required foreign keys and check constraints are enabled and trusted.
   - Record this migration only after all checks succeed.

 DBA note:
   Earlier migrations already create the primary keys, unique constraints,
   foreign keys, check constraints and several important indexes. This script
   intentionally avoids duplicating those indexes or changing accepted rules.
   Index choices are initial proposals and should be reviewed with actual query
   plans and representative data before production deployment.
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

IF DB_NAME() = N'master'
    THROW 51090, 'Run in the Company-FY operational database, not master.', 1;
GO
IF OBJECT_ID(N'dbo.AccountingProSchemaVersion', N'U') IS NULL
    THROW 51091, 'Schema version table missing; apply Migration 001.', 1;
GO
IF EXISTS (SELECT 1 FROM dbo.AccountingProSchemaVersion WHERE MigrationId=N'009_IndexesAndConstraints')
    THROW 51092, 'Migration 009 is already applied.', 1;
GO
IF EXISTS
(
    SELECT Required.MigrationId
    FROM (VALUES
        (N'001_CoreMasters'),(N'002_MasterExtensions'),(N'003_TaxConfiguration'),
        (N'004_VoucherConfiguration'),(N'005_StockEngine'),(N'006_VoucherTransactions'),
        (N'007_BillReferences'),(N'008_AuditAndReversal')
    ) AS Required(MigrationId)
    WHERE NOT EXISTS
    (
        SELECT 1 FROM dbo.AccountingProSchemaVersion AS V
        WHERE V.MigrationId=Required.MigrationId
    )
)
    THROW 51093, 'Migrations 001 through 008 must all be applied first.', 1;
GO

IF OBJECT_ID(N'dbo.Vouchers',N'U') IS NULL
 OR OBJECT_ID(N'dbo.VoucherItems',N'U') IS NULL
 OR OBJECT_ID(N'dbo.VoucherAccountingEntries',N'U') IS NULL
 OR OBJECT_ID(N'dbo.Accounts',N'U') IS NULL
 OR OBJECT_ID(N'dbo.Items',N'U') IS NULL
 OR OBJECT_ID(N'dbo.StockLedger',N'U') IS NULL
 OR OBJECT_ID(N'dbo.BillReferences',N'U') IS NULL
 OR OBJECT_ID(N'dbo.AuditTrailLogs',N'U') IS NULL
    THROW 51094, 'One or more required transaction/master tables are missing.', 1;
GO

BEGIN TRY
    BEGIN TRANSACTION;

    /* Voucher work queues: draft listing and status/date filtering. */
    IF NOT EXISTS
    (
        SELECT 1 FROM sys.indexes
        WHERE object_id=OBJECT_ID(N'dbo.Vouchers')
          AND name=N'IX_Vouchers_Status_Date'
    )
    BEGIN
        CREATE NONCLUSTERED INDEX IX_Vouchers_Status_Date
            ON dbo.Vouchers(VoucherStatus, VoucherDate, VoucherTypeId)
            INCLUDE (SeriesId, VoucherNo, PartyAccountId, GrandTotal, CreatedAtUtc);
    END;

    /* Voucher detail retrieval by voucher and item, useful for item-wise reports. */
    IF NOT EXISTS
    (
        SELECT 1 FROM sys.indexes
        WHERE object_id=OBJECT_ID(N'dbo.VoucherItems')
          AND name=N'IX_VoucherItems_Voucher_Item'
    )
    BEGIN
        CREATE NONCLUSTERED INDEX IX_VoucherItems_Voucher_Item
            ON dbo.VoucherItems(VoucherId, ItemId)
            INCLUDE ([LineNo], WarehouseId, Quantity, BaseQuantity, LineTotal);
    END;

    /* Voucher-level accounting drill-down and ledger report support. */
    IF NOT EXISTS
    (
        SELECT 1 FROM sys.indexes
        WHERE object_id=OBJECT_ID(N'dbo.VoucherAccountingEntries')
          AND name=N'IX_VoucherAccountingEntries_Voucher_Account'
    )
    BEGIN
        CREATE NONCLUSTERED INDEX IX_VoucherAccountingEntries_Voucher_Account
            ON dbo.VoucherAccountingEntries(VoucherId, AccountId)
            INCLUDE ([LineNo], EntrySide, Amount);
    END;

    /* Active account picker. Existing name/group/GSTIN indexes remain unchanged. */
    IF NOT EXISTS
    (
        SELECT 1 FROM sys.indexes
        WHERE object_id=OBJECT_ID(N'dbo.Accounts')
          AND name=N'IX_Accounts_Active_Name'
    )
    BEGIN
        CREATE NONCLUSTERED INDEX IX_Accounts_Active_Name
            ON dbo.Accounts(IsActive, AccountName)
            INCLUDE (AccountCode, GroupId, AccountType)
            WHERE IsActive=1;
    END;

    /* Active item picker. Existing item name/group/tax indexes remain unchanged. */
    IF NOT EXISTS
    (
        SELECT 1 FROM sys.indexes
        WHERE object_id=OBJECT_ID(N'dbo.Items')
          AND name=N'IX_Items_Active_Name'
    )
    BEGIN
        CREATE NONCLUSTERED INDEX IX_Items_Active_Name
            ON dbo.Items(IsActive, ItemName)
            INCLUDE (ItemCode, ItemGroupId, UnitId, TaxCategoryId)
            WHERE IsActive=1;
    END;

    /* Verify all foreign keys and check constraints are enabled and trusted. */
    IF EXISTS
    (
        SELECT 1 FROM sys.foreign_keys
        WHERE is_disabled=1 OR is_not_trusted=1
    )
        THROW 51095, 'Disabled or untrusted foreign key found. Resolve it before Migration 009.', 1;

    IF EXISTS
    (
        SELECT 1 FROM sys.check_constraints
        WHERE is_disabled=1 OR is_not_trusted=1
    )
        THROW 51096, 'Disabled or untrusted CHECK constraint found. Resolve it before Migration 009.', 1;

    INSERT INTO dbo.AccountingProSchemaVersion(MigrationId, Description)
    VALUES
    (
        N'009_IndexesAndConstraints',
        N'Add initial workload indexes and verify enabled, trusted foreign keys and check constraints'
    );

    COMMIT TRANSACTION;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;
GO

/* Verification result 1: migration history */
SELECT MigrationId, Description, AppliedAtUtc, AppliedBy
FROM dbo.AccountingProSchemaVersion
WHERE MigrationId IN
(
 N'001_CoreMasters',N'002_MasterExtensions',N'003_TaxConfiguration',
 N'004_VoucherConfiguration',N'005_StockEngine',N'006_VoucherTransactions',
 N'007_BillReferences',N'008_AuditAndReversal',N'009_IndexesAndConstraints'
)
ORDER BY MigrationId;
GO

/* Verification result 2: indexes introduced by this migration */
SELECT OBJECT_SCHEMA_NAME(I.object_id) AS SchemaName,
       OBJECT_NAME(I.object_id) AS TableName,
       I.name AS IndexName,
       I.type_desc AS IndexType,
       I.is_disabled AS IsDisabled
FROM sys.indexes AS I
WHERE I.name IN
(
 N'IX_Vouchers_Status_Date',
 N'IX_VoucherItems_Voucher_Item',
 N'IX_VoucherAccountingEntries_Voucher_Account',
 N'IX_Accounts_Active_Name',
 N'IX_Items_Active_Name'
)
ORDER BY TableName, IndexName;
GO

/* Verification result 3: constraint health */
SELECT
 (SELECT COUNT(*) FROM sys.foreign_keys WHERE is_disabled=0 AND is_not_trusted=0) AS EnabledTrustedForeignKeys,
 (SELECT COUNT(*) FROM sys.foreign_keys WHERE is_disabled=1 OR is_not_trusted=1) AS ForeignKeysNeedingAttention,
 (SELECT COUNT(*) FROM sys.check_constraints WHERE is_disabled=0 AND is_not_trusted=0) AS EnabledTrustedCheckConstraints,
 (SELECT COUNT(*) FROM sys.check_constraints WHERE is_disabled=1 OR is_not_trusted=1) AS CheckConstraintsNeedingAttention;
GO
