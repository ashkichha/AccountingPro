/*
    AccountingPro - Operational Database
    Migration: 002_MasterExtensions.sql
    Status: PROPOSED / NOT PRODUCTION APPROVED
    Target: SQL Server 2016+

    Prerequisite:
      001_CoreMasters must be successfully applied in the target Company-FY database.

    Scope:
      - Item-specific unit conversions
      - Batch master records
      - Batch-wise opening stock records

    Confirmed business rules reflected here:
      - Unit conversion can be item-specific.
      - Opening stock is maintained batch-wise.
      - Inventory supports multiple warehouses.

    DBA proposals:
      - A batch is identified within an item + warehouse by BatchCode.
      - Opening quantities and costs are stored as immutable opening snapshots;
        later stock movements will be recorded in the stock ledger in a later migration.
      - This migration does not create running stock balances or FIFO allocation logic.
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

IF OBJECT_ID(N'dbo.AccountingProSchemaVersion', N'U') IS NULL
    THROW 51020, 'AccountingProSchemaVersion is missing. Apply 001_CoreMasters first.', 1;
GO

IF NOT EXISTS
(
    SELECT 1
    FROM dbo.AccountingProSchemaVersion
    WHERE MigrationId = N'001_CoreMasters'
)
    THROW 51021, 'Migration 001_CoreMasters is not recorded as applied in this database.', 1;
GO

IF EXISTS
(
    SELECT 1
    FROM dbo.AccountingProSchemaVersion
    WHERE MigrationId = N'002_MasterExtensions'
)
    THROW 51022, 'Migration 002_MasterExtensions has already been applied.', 1;
GO

BEGIN TRY
    BEGIN TRANSACTION;

    CREATE TABLE dbo.ItemUnitConversions
    (
        ItemUnitConversionId BIGINT IDENTITY(1,1) NOT NULL
            CONSTRAINT PK_ItemUnitConversions PRIMARY KEY,
        ItemId               INT NOT NULL,
        FromUnitId           INT NOT NULL,
        ToUnitId             INT NOT NULL,
        ConversionFactor     DECIMAL(19,8) NOT NULL,
        IsDefault            BIT NOT NULL
            CONSTRAINT DF_ItemUnitConversions_IsDefault DEFAULT (0),
        IsActive             BIT NOT NULL
            CONSTRAINT DF_ItemUnitConversions_IsActive DEFAULT (1),
        CreatedAtUtc         DATETIME2(0) NOT NULL
            CONSTRAINT DF_ItemUnitConversions_CreatedAtUtc DEFAULT SYSUTCDATETIME(),
        RowVer               ROWVERSION NOT NULL,
        CONSTRAINT FK_ItemUnitConversions_Items
            FOREIGN KEY (ItemId) REFERENCES dbo.Items(ItemId),
        CONSTRAINT FK_ItemUnitConversions_FromUnit
            FOREIGN KEY (FromUnitId) REFERENCES dbo.Units(UnitId),
        CONSTRAINT FK_ItemUnitConversions_ToUnit
            FOREIGN KEY (ToUnitId) REFERENCES dbo.Units(UnitId),
        CONSTRAINT UQ_ItemUnitConversions_ItemUnitPair
            UNIQUE (ItemId, FromUnitId, ToUnitId),
        CONSTRAINT CK_ItemUnitConversions_PositiveFactor
            CHECK (ConversionFactor > 0),
        CONSTRAINT CK_ItemUnitConversions_DifferentUnits
            CHECK (FromUnitId <> ToUnitId)
    );

    CREATE INDEX IX_ItemUnitConversions_ItemId
        ON dbo.ItemUnitConversions(ItemId, IsActive)
        INCLUDE (FromUnitId, ToUnitId, ConversionFactor, IsDefault);

    CREATE UNIQUE INDEX UX_ItemUnitConversions_OneDefaultPerItem
        ON dbo.ItemUnitConversions(ItemId)
        WHERE IsDefault = 1 AND IsActive = 1;

    CREATE TABLE dbo.StockBatches
    (
        BatchId              BIGINT IDENTITY(1,1) NOT NULL
            CONSTRAINT PK_StockBatches PRIMARY KEY,
        ItemId               INT NOT NULL,
        WarehouseId          INT NOT NULL,
        BatchCode            NVARCHAR(80) NOT NULL,
        ManufacturingDate    DATE NULL,
        ExpiryDate           DATE NULL,
        CreatedAtUtc         DATETIME2(0) NOT NULL
            CONSTRAINT DF_StockBatches_CreatedAtUtc DEFAULT SYSUTCDATETIME(),
        IsActive             BIT NOT NULL
            CONSTRAINT DF_StockBatches_IsActive DEFAULT (1),
        RowVer               ROWVERSION NOT NULL,
        CONSTRAINT FK_StockBatches_Items
            FOREIGN KEY (ItemId) REFERENCES dbo.Items(ItemId),
        CONSTRAINT FK_StockBatches_Warehouses
            FOREIGN KEY (WarehouseId) REFERENCES dbo.Warehouses(WarehouseId),
        CONSTRAINT UQ_StockBatches_ItemWarehouseBatch
            UNIQUE (ItemId, WarehouseId, BatchCode),
        CONSTRAINT CK_StockBatches_ExpiryDate
            CHECK (ExpiryDate IS NULL OR ManufacturingDate IS NULL OR ExpiryDate >= ManufacturingDate)
    );

    CREATE INDEX IX_StockBatches_ItemWarehouse
        ON dbo.StockBatches(ItemId, WarehouseId, IsActive)
        INCLUDE (BatchCode, ManufacturingDate, ExpiryDate);

    CREATE TABLE dbo.ItemOpeningStockBatches
    (
        ItemOpeningStockBatchId BIGINT IDENTITY(1,1) NOT NULL
            CONSTRAINT PK_ItemOpeningStockBatches PRIMARY KEY,
        BatchId                 BIGINT NOT NULL,
        OpeningDate             DATE NOT NULL,
        OpeningQty              DECIMAL(19,4) NOT NULL,
        UnitCost                DECIMAL(19,4) NOT NULL,
        OpeningValue            DECIMAL(19,2) NOT NULL,
        Narration               NVARCHAR(500) NULL,
        CreatedAtUtc            DATETIME2(0) NOT NULL
            CONSTRAINT DF_ItemOpeningStockBatches_CreatedAtUtc DEFAULT SYSUTCDATETIME(),
        CONSTRAINT FK_ItemOpeningStockBatches_StockBatches
            FOREIGN KEY (BatchId) REFERENCES dbo.StockBatches(BatchId),
        CONSTRAINT UQ_ItemOpeningStockBatches_Batch UNIQUE (BatchId),
        CONSTRAINT CK_ItemOpeningStockBatches_OpeningQty CHECK (OpeningQty >= 0),
        CONSTRAINT CK_ItemOpeningStockBatches_UnitCost CHECK (UnitCost >= 0),
        CONSTRAINT CK_ItemOpeningStockBatches_OpeningValue CHECK (OpeningValue >= 0)
    );

    CREATE INDEX IX_ItemOpeningStockBatches_OpeningDate
        ON dbo.ItemOpeningStockBatches(OpeningDate)
        INCLUDE (BatchId, OpeningQty, UnitCost, OpeningValue);

    INSERT INTO dbo.AccountingProSchemaVersion
        (MigrationId, Description)
    VALUES
        (N'002_MasterExtensions', N'Item-specific unit conversions and batch-wise opening stock');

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
WHERE MigrationId IN (N'001_CoreMasters', N'002_MasterExtensions')
ORDER BY MigrationId;

SELECT s.name AS SchemaName, t.name AS TableName
FROM sys.tables AS t
INNER JOIN sys.schemas AS s ON s.schema_id = t.schema_id
WHERE t.name IN (N'ItemUnitConversions', N'StockBatches', N'ItemOpeningStockBatches')
ORDER BY t.name;
GO
