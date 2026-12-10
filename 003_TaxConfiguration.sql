/*
    AccountingPro - Operational Database
    Migration: 003_TaxConfiguration.sql
    Status: PROPOSED / NOT PRODUCTION APPROVED
    Target: SQL Server 2016+

    Prerequisites:
      001_CoreMasters and 002_MasterExtensions must be applied.

    Confirmed business rule:
      - Tax slab selection is based on each individual item's taxable value.
      - Slabs are effective-dated; historical rates remain available.

    Design interpretation (DBA proposal; confirm against applicable tax rules):
      - TaxCategorySlabs.ThresholdAmount is the inclusive lower bound.
      - UpperThresholdAmount is the exclusive upper bound; NULL means no upper limit.
      - EffectiveFrom and EffectiveTo are inclusive calendar dates.
      - For a given tax category, tax point date and item taxable value, exactly
        one slab must match for GST/COMPOSITE categories.
      - EXEMPT, NIL and NON_GST categories return zero GST/Cess and no slab.
      - CGST/SGST versus IGST split is determined later from supplier/recipient
        state and place-of-supply data; it is not hard-coded into a tax slab.

    Run once in the target Company-FY operational database.
    Do not edit an applied migration; create a new numbered migration instead.
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

IF OBJECT_ID(N'dbo.AccountingProSchemaVersion', N'U') IS NULL
    THROW 51030, 'AccountingProSchemaVersion is missing. Apply Migration 001 first.', 1;
GO

IF NOT EXISTS
(
    SELECT 1 FROM dbo.AccountingProSchemaVersion
    WHERE MigrationId = N'001_CoreMasters'
)
    THROW 51031, 'Migration 001_CoreMasters is not recorded as applied.', 1;
GO

IF NOT EXISTS
(
    SELECT 1 FROM dbo.AccountingProSchemaVersion
    WHERE MigrationId = N'002_MasterExtensions'
)
    THROW 51032, 'Migration 002_MasterExtensions is not recorded as applied.', 1;
GO

IF EXISTS
(
    SELECT 1 FROM dbo.AccountingProSchemaVersion
    WHERE MigrationId = N'003_TaxConfiguration'
)
    THROW 51033, 'Migration 003_TaxConfiguration has already been applied.', 1;
GO

BEGIN TRY
    BEGIN TRANSACTION;

    /*
       Existing ThresholdAmount is retained as the inclusive lower bound.
       Add an exclusive upper bound to represent value-based slabs.
       NULL upper bound represents the highest/open-ended slab.
    */
    ALTER TABLE dbo.TaxCategorySlabs
        ADD UpperThresholdAmount DECIMAL(19,2) NULL;

    /*
       Dynamic SQL is required here too: SQL Server may compile the
       constraint statement before the preceding ALTER TABLE adds the column.
    */
    EXEC(N'
        ALTER TABLE dbo.TaxCategorySlabs WITH CHECK
            ADD CONSTRAINT CK_TaxCategorySlabs_ThresholdRange
            CHECK
            (
                UpperThresholdAmount IS NULL
                OR UpperThresholdAmount > ThresholdAmount
            );
    ');

    /*
       Lookup index: category + effective period + lower bound.
       Upper bound and rates are included to support the item-value lookup.
    */
    /*
       Dynamic SQL delays compilation until after UpperThresholdAmount exists.
    */
    EXEC(N'
        CREATE INDEX IX_TaxCategorySlabs_ItemValueLookup
            ON dbo.TaxCategorySlabs
            (TaxCategoryId, EffectiveFrom, EffectiveTo, ThresholdAmount DESC)
            INCLUDE (UpperThresholdAmount, GstRate, CessRate);
    ');

    /*
       Returns the applicable tax slab for one item line.
       @TaxableValue must be the taxable value of this item line, not the
       voucher/invoice total. Rounding policy is applied by the voucher engine.

       A GST/COMPOSITE category must resolve to exactly one effective slab.
       Overlapping slabs are rejected at lookup time rather than silently
       selecting an arbitrary rate.
    */
    EXEC(N'
    CREATE OR ALTER PROCEDURE dbo.usp_GetApplicableItemTaxSlab
        @ItemId          INT,
        @TaxableValue    DECIMAL(19,2),
        @TaxPointDate    DATE
    AS
    BEGIN
        SET NOCOUNT ON;

        IF @ItemId IS NULL OR @TaxableValue IS NULL OR @TaxPointDate IS NULL
            THROW 51034, ''ItemId, TaxableValue and TaxPointDate are required.'', 1;

        IF @TaxableValue < 0
            THROW 51035, ''TaxableValue cannot be negative.'', 1;

        DECLARE @TaxCategoryId INT;
        DECLARE @TaxType VARCHAR(15);

        SELECT
            @TaxCategoryId = i.TaxCategoryId,
            @TaxType = tc.TaxType
        FROM dbo.Items AS i
        LEFT JOIN dbo.TaxCategories AS tc
            ON tc.TaxCategoryId = i.TaxCategoryId
        WHERE i.ItemId = @ItemId;

        IF @@ROWCOUNT = 0
            THROW 51036, ''The specified ItemId does not exist.'', 1;

        IF @TaxCategoryId IS NULL OR @TaxType IS NULL
            THROW 51037, ''The item does not have a tax category assigned.'', 1;

        IF @TaxType IN (''EXEMPT'', ''NIL'', ''NON_GST'')
        BEGIN
            SELECT
                @ItemId AS ItemId,
                @TaxCategoryId AS TaxCategoryId,
                @TaxType AS TaxType,
                CAST(NULL AS BIGINT) AS TaxSlabId,
                @TaxPointDate AS TaxPointDate,
                @TaxableValue AS ItemTaxableValue,
                CAST(0 AS DECIMAL(9,4)) AS GstRate,
                CAST(0 AS DECIMAL(9,4)) AS CessRate;
            RETURN;
        END;

        IF @TaxType NOT IN (''GST'', ''COMPOSITE'')
            THROW 51038, ''Unsupported tax category type for slab lookup.'', 1;

        DECLARE @Matches TABLE
        (
            TaxSlabId BIGINT NOT NULL,
            GstRate DECIMAL(9,4) NOT NULL,
            CessRate DECIMAL(9,4) NOT NULL,
            ThresholdAmount DECIMAL(19,2) NOT NULL,
            UpperThresholdAmount DECIMAL(19,2) NULL
        );

        INSERT INTO @Matches
            (TaxSlabId, GstRate, CessRate, ThresholdAmount, UpperThresholdAmount)
        SELECT
            s.TaxSlabId,
            s.GstRate,
            s.CessRate,
            s.ThresholdAmount,
            s.UpperThresholdAmount
        FROM dbo.TaxCategorySlabs AS s
        WHERE s.TaxCategoryId = @TaxCategoryId
          AND s.EffectiveFrom <= @TaxPointDate
          AND (s.EffectiveTo IS NULL OR s.EffectiveTo >= @TaxPointDate)
          AND @TaxableValue >= s.ThresholdAmount
          AND (s.UpperThresholdAmount IS NULL OR @TaxableValue < s.UpperThresholdAmount);

        IF (SELECT COUNT(*) FROM @Matches) = 0
            THROW 51039, ''No effective tax slab matches this item taxable value and tax point date.'', 1;

        IF (SELECT COUNT(*) FROM @Matches) > 1
            THROW 51040, ''More than one tax slab matches. Correct overlapping slab configuration.'', 1;

        SELECT
            @ItemId AS ItemId,
            @TaxCategoryId AS TaxCategoryId,
            @TaxType AS TaxType,
            m.TaxSlabId,
            @TaxPointDate AS TaxPointDate,
            @TaxableValue AS ItemTaxableValue,
            m.GstRate,
            m.CessRate,
            m.ThresholdAmount,
            m.UpperThresholdAmount
        FROM @Matches AS m;
    END;
    ');

    INSERT INTO dbo.AccountingProSchemaVersion
        (MigrationId, Description)
    VALUES
        (N'003_TaxConfiguration',
         N'Add item taxable-value slab ranges and item tax slab lookup procedure');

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
    N'003_TaxConfiguration'
)
ORDER BY MigrationId;
GO

SELECT
    c.name AS ColumnName,
    TYPE_NAME(c.user_type_id) AS DataType,
    c.max_length AS MaxLength,
    c.is_nullable AS IsNullable
FROM sys.columns AS c
WHERE c.object_id = OBJECT_ID(N'dbo.TaxCategorySlabs')
  AND c.name IN
  (
      N'ThresholdAmount',
      N'UpperThresholdAmount',
      N'GstRate',
      N'CessRate'
  )
ORDER BY c.column_id;
GO

SELECT
    OBJECT_SCHEMA_NAME(p.object_id) AS SchemaName,
    p.name AS ProcedureName
FROM sys.procedures AS p
WHERE p.name = N'usp_GetApplicableItemTaxSlab';
GO
