/*
    AccountingPro - Operational Database
    Migration: 005_StockEngine.sql
    Status: PROPOSED / NOT PRODUCTION APPROVED
    Target: SQL Server 2016+

    Prerequisites:
      001_CoreMasters
      002_MasterExtensions
      003_TaxConfiguration
      004_VoucherConfiguration

    Confirmed business rules:
      - Inventory valuation method is FIFO.
      - Negative stock is blocked.
      - Multiple warehouses are supported.
      - Opening stock is batch-based.

    DBA implementation notes:
      - StockLedger is the append-only movement source of truth.
      - StockBalances and StockBatchBalances are transactional summaries.
      - Summaries must only be changed by approved stock posting procedures.
      - FIFO ordering is MovementDate, then StockLedgerId (stable tie-breaker).
      - This migration creates storage and constraints, not posting procedures.
      - SourceDocumentId / SourceLineId are intentionally not FK-linked yet:
        voucher transaction tables are introduced in a later migration.
      - Opening stock rows are not automatically posted by this migration.
        An opening-stock posting/import routine must create the initial ledger
        movement and update both balance tables atomically.
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

IF DB_NAME() = N'master'
    THROW 51050, 'Run Migration 005 in the Company-FY operational database, not master.', 1;
GO

IF OBJECT_ID(N'dbo.AccountingProSchemaVersion', N'U') IS NULL
    THROW 51051, 'AccountingProSchemaVersion is missing. Apply Migration 001 first.', 1;
GO

IF NOT EXISTS (SELECT 1 FROM dbo.AccountingProSchemaVersion WHERE MigrationId = N'001_CoreMasters')
    THROW 51052, 'Migration 001_CoreMasters is not recorded as applied.', 1;
GO
IF NOT EXISTS (SELECT 1 FROM dbo.AccountingProSchemaVersion WHERE MigrationId = N'002_MasterExtensions')
    THROW 51053, 'Migration 002_MasterExtensions is not recorded as applied.', 1;
GO
IF NOT EXISTS (SELECT 1 FROM dbo.AccountingProSchemaVersion WHERE MigrationId = N'003_TaxConfiguration')
    THROW 51054, 'Migration 003_TaxConfiguration is not recorded as applied.', 1;
GO
IF NOT EXISTS (SELECT 1 FROM dbo.AccountingProSchemaVersion WHERE MigrationId = N'004_VoucherConfiguration')
    THROW 51055, 'Migration 004_VoucherConfiguration is not recorded as applied.', 1;
GO
IF EXISTS (SELECT 1 FROM dbo.AccountingProSchemaVersion WHERE MigrationId = N'005_StockEngine')
    THROW 51056, 'Migration 005_StockEngine has already been applied.', 1;
GO

IF OBJECT_ID(N'dbo.Items', N'U') IS NULL
   OR OBJECT_ID(N'dbo.Warehouses', N'U') IS NULL
   OR OBJECT_ID(N'dbo.StockBatches', N'U') IS NULL
   OR OBJECT_ID(N'dbo.ItemOpeningStockBatches', N'U') IS NULL
    THROW 51057, 'Required stock master tables are missing. Verify migrations 001 and 002.', 1;
GO

BEGIN TRY
    BEGIN TRANSACTION;

    /*
       Append-only stock movement ledger.
       QtyIn/QtyOut and ValueIn/ValueOut are stored separately to avoid
       ambiguous sign conventions in accounting and inventory reports.
    */
    CREATE TABLE dbo.StockLedger
    (
        StockLedgerId       BIGINT IDENTITY(1,1) NOT NULL
            CONSTRAINT PK_StockLedger PRIMARY KEY,
        ItemId              INT NOT NULL,
        WarehouseId         INT NOT NULL,
        BatchId             BIGINT NULL,
        MovementDate        DATE NOT NULL,
        MovementType        VARCHAR(24) NOT NULL,
        SourceModule        VARCHAR(24) NOT NULL,
        SourceDocumentId    BIGINT NULL,
        SourceLineId        BIGINT NULL,
        QtyIn               DECIMAL(19,4) NOT NULL
            CONSTRAINT DF_StockLedger_QtyIn DEFAULT (0),
        QtyOut              DECIMAL(19,4) NOT NULL
            CONSTRAINT DF_StockLedger_QtyOut DEFAULT (0),
        UnitCost            DECIMAL(19,4) NOT NULL
            CONSTRAINT DF_StockLedger_UnitCost DEFAULT (0),
        ValueIn             DECIMAL(19,2) NOT NULL
            CONSTRAINT DF_StockLedger_ValueIn DEFAULT (0),
        ValueOut            DECIMAL(19,2) NOT NULL
            CONSTRAINT DF_StockLedger_ValueOut DEFAULT (0),
        Narration           NVARCHAR(500) NULL,
        CreatedAtUtc        DATETIME2(0) NOT NULL
            CONSTRAINT DF_StockLedger_CreatedAtUtc DEFAULT SYSUTCDATETIME(),
        CreatedBy           NVARCHAR(128) NOT NULL
            CONSTRAINT DF_StockLedger_CreatedBy DEFAULT ORIGINAL_LOGIN(),
        CONSTRAINT FK_StockLedger_Items
            FOREIGN KEY (ItemId) REFERENCES dbo.Items(ItemId),
        CONSTRAINT FK_StockLedger_Warehouses
            FOREIGN KEY (WarehouseId) REFERENCES dbo.Warehouses(WarehouseId),
        CONSTRAINT FK_StockLedger_Batches
            FOREIGN KEY (BatchId) REFERENCES dbo.StockBatches(BatchId),
        CONSTRAINT CK_StockLedger_MovementType CHECK
            (MovementType IN ('OPENING','PURCHASE','SALE','SALE_RETURN',
                              'PURCHASE_RETURN','TRANSFER_IN','TRANSFER_OUT',
                              'ADJUSTMENT_IN','ADJUSTMENT_OUT','PRODUCTION_IN',
                              'CONSUMPTION_OUT','REVERSAL')),
        CONSTRAINT CK_StockLedger_SourceModule CHECK
            (SourceModule IN ('OPENING','VOUCHER','STOCK_ADJUSTMENT',
                              'STOCK_TRANSFER','PRODUCTION','SYSTEM')),
        CONSTRAINT CK_StockLedger_Quantity CHECK
            (QtyIn >= 0 AND QtyOut >= 0 AND NOT (QtyIn > 0 AND QtyOut > 0)),
        CONSTRAINT CK_StockLedger_Value CHECK
            (ValueIn >= 0 AND ValueOut >= 0 AND NOT (ValueIn > 0 AND ValueOut > 0)),
        CONSTRAINT CK_StockLedger_UnitCost CHECK (UnitCost >= 0),
        CONSTRAINT CK_StockLedger_NonZeroMovement CHECK
            (QtyIn > 0 OR QtyOut > 0 OR ValueIn > 0 OR ValueOut > 0),
        CONSTRAINT CK_StockLedger_BatchRequiredForQty CHECK
            (BatchId IS NOT NULL OR (QtyIn = 0 AND QtyOut = 0))
    );

    CREATE INDEX IX_StockLedger_ItemWarehouseDate
        ON dbo.StockLedger(ItemId, WarehouseId, MovementDate, StockLedgerId)
        INCLUDE (BatchId, MovementType, QtyIn, QtyOut, ValueIn, ValueOut, UnitCost);

    CREATE INDEX IX_StockLedger_BatchDate
        ON dbo.StockLedger(BatchId, MovementDate, StockLedgerId)
        INCLUDE (ItemId, WarehouseId, QtyIn, QtyOut, ValueIn, ValueOut)
        WHERE BatchId IS NOT NULL;

    CREATE UNIQUE INDEX UX_StockLedger_SourceLineMovement
        ON dbo.StockLedger(SourceModule, SourceDocumentId, SourceLineId, MovementType)
        WHERE SourceDocumentId IS NOT NULL AND SourceLineId IS NOT NULL;

    /*
       Item/warehouse summary. One row is maintained for each stocked item
       and warehouse as soon as the item is first initialized there.
    */
    CREATE TABLE dbo.StockBalances
    (
        StockBalanceId      BIGINT IDENTITY(1,1) NOT NULL
            CONSTRAINT PK_StockBalances PRIMARY KEY,
        ItemId              INT NOT NULL,
        WarehouseId         INT NOT NULL,
        QtyOnHand           DECIMAL(19,4) NOT NULL
            CONSTRAINT DF_StockBalances_QtyOnHand DEFAULT (0),
        ValueOnHand         DECIMAL(19,2) NOT NULL
            CONSTRAINT DF_StockBalances_ValueOnHand DEFAULT (0),
        LastMovementDate    DATE NULL,
        UpdatedAtUtc        DATETIME2(0) NOT NULL
            CONSTRAINT DF_StockBalances_UpdatedAtUtc DEFAULT SYSUTCDATETIME(),
        RowVer              ROWVERSION NOT NULL,
        CONSTRAINT FK_StockBalances_Items
            FOREIGN KEY (ItemId) REFERENCES dbo.Items(ItemId),
        CONSTRAINT FK_StockBalances_Warehouses
            FOREIGN KEY (WarehouseId) REFERENCES dbo.Warehouses(WarehouseId),
        CONSTRAINT UQ_StockBalances_ItemWarehouse UNIQUE (ItemId, WarehouseId),
        CONSTRAINT CK_StockBalances_QtyNonNegative CHECK (QtyOnHand >= 0),
        CONSTRAINT CK_StockBalances_ValueNonNegative CHECK (ValueOnHand >= 0)
    );

    CREATE TABLE dbo.StockBatchBalances
    (
        StockBatchBalanceId BIGINT IDENTITY(1,1) NOT NULL
            CONSTRAINT PK_StockBatchBalances PRIMARY KEY,
        BatchId             BIGINT NOT NULL,
        QtyOnHand           DECIMAL(19,4) NOT NULL
            CONSTRAINT DF_StockBatchBalances_QtyOnHand DEFAULT (0),
        ValueOnHand         DECIMAL(19,2) NOT NULL
            CONSTRAINT DF_StockBatchBalances_ValueOnHand DEFAULT (0),
        LastMovementDate    DATE NULL,
        UpdatedAtUtc        DATETIME2(0) NOT NULL
            CONSTRAINT DF_StockBatchBalances_UpdatedAtUtc DEFAULT SYSUTCDATETIME(),
        RowVer              ROWVERSION NOT NULL,
        CONSTRAINT FK_StockBatchBalances_Batches
            FOREIGN KEY (BatchId) REFERENCES dbo.StockBatches(BatchId),
        CONSTRAINT UQ_StockBatchBalances_Batch UNIQUE (BatchId),
        CONSTRAINT CK_StockBatchBalances_QtyNonNegative CHECK (QtyOnHand >= 0),
        CONSTRAINT CK_StockBatchBalances_ValueNonNegative CHECK (ValueOnHand >= 0)
    );

    CREATE INDEX IX_StockBatchBalances_FIFO
        ON dbo.StockBatchBalances(BatchId)
        INCLUDE (QtyOnHand, ValueOnHand, LastMovementDate);

    /*
       Initialize zero balance rows for existing opening-stock batches.
       Quantities/values remain zero until an explicit opening-stock posting
       routine writes the corresponding StockLedger entries.
    */
    INSERT INTO dbo.StockBalances(ItemId, WarehouseId)
    SELECT DISTINCT sb.ItemId, sb.WarehouseId
    FROM dbo.StockBatches AS sb
    WHERE NOT EXISTS
    (
        SELECT 1
        FROM dbo.StockBalances AS x
        WHERE x.ItemId = sb.ItemId
          AND x.WarehouseId = sb.WarehouseId
    );

    INSERT INTO dbo.StockBatchBalances(BatchId)
    SELECT sb.BatchId
    FROM dbo.StockBatches AS sb
    WHERE NOT EXISTS
    (
        SELECT 1
        FROM dbo.StockBatchBalances AS x
        WHERE x.BatchId = sb.BatchId
    );

    INSERT INTO dbo.AccountingProSchemaVersion(MigrationId, Description)
    VALUES
    (
        N'005_StockEngine',
        N'Create append-only stock ledger, item-warehouse balances and FIFO batch balances'
    );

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
    N'004_VoucherConfiguration',
    N'005_StockEngine'
)
ORDER BY MigrationId;
GO

SELECT
    t.name AS TableName,
    COUNT(c.column_id) AS ColumnCount
FROM sys.tables AS t
INNER JOIN sys.columns AS c ON c.object_id = t.object_id
WHERE t.name IN
(
    N'StockLedger',
    N'StockBalances',
    N'StockBatchBalances'
)
GROUP BY t.name
ORDER BY t.name;
GO

SELECT
    (SELECT COUNT(*) FROM dbo.StockBalances) AS StockBalanceRows,
    (SELECT COUNT(*) FROM dbo.StockBatchBalances) AS StockBatchBalanceRows,
    (SELECT COUNT(*) FROM dbo.StockLedger) AS StockLedgerRows;
GO
