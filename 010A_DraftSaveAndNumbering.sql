/*
  AccountingPro - Migration 010A: Draft Save and Voucher Number Allocation
  Status: PROPOSED / TEST ONLY / NOT PRODUCTION APPROVED
  Target: SQL Server 2016+
  Prerequisites: Migrations 001 through 009 must be applied.

  Scope of this part:
    - Create a procedure to create a NEW draft voucher header.
    - Allocate its number on first save, not at posting.
    - Support manual numbering when the series allows it.
    - Never reuse a number already present in Vouchers (including cancelled drafts/vouchers).
    - Use a transaction and lock the SeriesId + FinancialYearKey counter row.

  Important limitations:
    - This procedure creates the voucher HEADER only. Voucher line/sundry/transport
      persistence and draft editing are separate procedures in later parts.
    - FinancialYearKey must be supplied by the application and validated against the
      selected company-FY context. This operational DB represents one Company + one FY.
    - Number formatting proposal: Prefix + NumberSeparator + numeric number +
      NumberSeparator + Suffix; empty components are omitted.
    - Manual numbers are treated as exact display strings. Auto numbering skips any
      display number already used, including a manually entered number.
    - Do not run against production data.
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

IF DB_NAME() = N'master'
    THROW 51090, 'Run in the AccountingPro Company-FY operational database, not master.', 1;
GO

IF OBJECT_ID(N'dbo.AccountingProSchemaVersion', N'U') IS NULL
    THROW 51091, 'Schema version table is missing.', 1;
GO

IF NOT EXISTS (SELECT 1 FROM dbo.AccountingProSchemaVersion WHERE MigrationId=N'001_CoreMasters')
 OR NOT EXISTS (SELECT 1 FROM dbo.AccountingProSchemaVersion WHERE MigrationId=N'002_MasterExtensions')
 OR NOT EXISTS (SELECT 1 FROM dbo.AccountingProSchemaVersion WHERE MigrationId=N'003_TaxConfiguration')
 OR NOT EXISTS (SELECT 1 FROM dbo.AccountingProSchemaVersion WHERE MigrationId=N'004_VoucherConfiguration')
 OR NOT EXISTS (SELECT 1 FROM dbo.AccountingProSchemaVersion WHERE MigrationId=N'005_StockEngine')
 OR NOT EXISTS (SELECT 1 FROM dbo.AccountingProSchemaVersion WHERE MigrationId=N'006_VoucherTransactions')
 OR NOT EXISTS (SELECT 1 FROM dbo.AccountingProSchemaVersion WHERE MigrationId=N'007_BillReferences')
 OR NOT EXISTS (SELECT 1 FROM dbo.AccountingProSchemaVersion WHERE MigrationId=N'008_AuditAndReversal')
 OR NOT EXISTS (SELECT 1 FROM dbo.AccountingProSchemaVersion WHERE MigrationId=N'009_IndexesAndConstraints')
    THROW 51092, 'Migrations 001 through 009 must all be recorded as applied.', 1;
GO

IF OBJECT_ID(N'dbo.Vouchers', N'U') IS NULL
 OR OBJECT_ID(N'dbo.VoucherSeries', N'U') IS NULL
 OR OBJECT_ID(N'dbo.VoucherSeriesCounters', N'U') IS NULL
 OR OBJECT_ID(N'dbo.VoucherTypes', N'U') IS NULL
    THROW 51093, 'Required voucher tables are missing.', 1;
GO

CREATE OR ALTER PROCEDURE dbo.usp_SaveVoucherDraftHeader
    @VoucherTypeId       INT,
    @SeriesId            INT,
    @FinancialYearKey    NVARCHAR(20),
    @VoucherDate         DATE,
    @PartyAccountId      INT = NULL,
    @SalePurchaseTypeId  INT = NULL,
    @ManualVoucherNo     NVARCHAR(80) = NULL,
    @DocumentDate        DATE = NULL,
    @DueDate             DATE = NULL,
    @PlaceOfSupplyStateCode CHAR(2) = NULL,
    @Narration           NVARCHAR(1000) = NULL,
    @CreatedBy           NVARCHAR(128) = NULL,
    @VoucherId           BIGINT OUTPUT,
    @AllocatedVoucherNo  NVARCHAR(80) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE
        @AllowManual BIT,
        @StartingNumber BIGINT,
        @LastNumber BIGINT,
        @NextNumber BIGINT,
        @Prefix NVARCHAR(30),
        @Suffix NVARCHAR(30),
        @Separator NVARCHAR(5),
        @VoucherNo NVARCHAR(80),
        @VoucherClass VARCHAR(20),
        @RequiresParty BIT,
        @CounterExists BIT = 0,
        @Attempt INT = 0,
        @MaxAttempts INT = 10000,
        @Actor NVARCHAR(128);

    SET @VoucherId = NULL;
    SET @AllocatedVoucherNo = NULL;
    SET @Actor = COALESCE(NULLIF(LTRIM(RTRIM(@CreatedBy)),N''), ORIGINAL_LOGIN());

    IF @VoucherTypeId IS NULL OR @SeriesId IS NULL OR @VoucherDate IS NULL
        THROW 51100, 'Voucher type, series and voucher date are required.', 1;
    IF NULLIF(LTRIM(RTRIM(@FinancialYearKey)),N'') IS NULL
        THROW 51101, 'FinancialYearKey is required.', 1;
    IF LEN(@FinancialYearKey) > 20
        THROW 51102, 'FinancialYearKey cannot exceed 20 characters.', 1;
    IF @DueDate IS NOT NULL AND @DueDate < @VoucherDate
        THROW 51103, 'DueDate cannot be earlier than VoucherDate.', 1;
    IF NULLIF(LTRIM(RTRIM(@ManualVoucherNo)),N'') IS NOT NULL
       AND LEN(@ManualVoucherNo) > 80
        THROW 51104, 'Manual voucher number cannot exceed 80 characters.', 1;

    BEGIN TRY
        BEGIN TRANSACTION;

        /* Lock and validate the selected active series and voucher type. */
        SELECT
            @AllowManual = s.AllowManualNumbering,
            @StartingNumber = s.StartingNumber,
            @Prefix = s.Prefix,
            @Suffix = s.Suffix,
            @Separator = s.NumberSeparator,
            @VoucherClass = vt.VoucherClass,
            @RequiresParty = vt.RequiresParty
        FROM dbo.VoucherSeries AS s WITH (UPDLOCK, HOLDLOCK)
        INNER JOIN dbo.VoucherTypes AS vt ON vt.VoucherTypeId = s.VoucherTypeId
        WHERE s.SeriesId = @SeriesId
          AND s.VoucherTypeId = @VoucherTypeId
          AND s.IsActive = 1
          AND vt.IsActive = 1;

        IF @StartingNumber IS NULL
            THROW 51105, 'Selected voucher series is missing, inactive, or belongs to another voucher type.', 1;
        IF @RequiresParty = 1 AND @PartyAccountId IS NULL
            THROW 51106, 'This voucher type requires a party account.', 1;
        IF @ManualVoucherNo IS NOT NULL AND @AllowManual = 0
            THROW 51107, 'Manual numbering is disabled for the selected series.', 1;

        IF @ManualVoucherNo IS NOT NULL
        BEGIN
            SET @VoucherNo = LTRIM(RTRIM(@ManualVoucherNo));
            IF EXISTS
            (
                SELECT 1
                FROM dbo.Vouchers WITH (UPDLOCK, HOLDLOCK)
                WHERE VoucherTypeId = @VoucherTypeId
                  AND SeriesId = @SeriesId
                  AND FinancialYearKey = @FinancialYearKey
                  AND VoucherNo = @VoucherNo
            )
                THROW 51108, 'The manual voucher number is already used; cancelled numbers are not reusable.', 1;
        END
        ELSE
        BEGIN
            /* Create the FY counter row safely if it does not exist. */
            SELECT @LastNumber = LastNumber, @CounterExists = 1
            FROM dbo.VoucherSeriesCounters WITH (UPDLOCK, HOLDLOCK)
            WHERE SeriesId = @SeriesId
              AND FinancialYearKey = @FinancialYearKey;

            IF @CounterExists = 0
            BEGIN
                INSERT INTO dbo.VoucherSeriesCounters(SeriesId, FinancialYearKey, LastNumber)
                VALUES(@SeriesId, @FinancialYearKey, @StartingNumber - 1);
                SET @LastNumber = @StartingNumber - 1;
            END;

            /* Skip display numbers already consumed by manual entries or cancelled vouchers. */
            WHILE @Attempt < @MaxAttempts
            BEGIN
                SET @NextNumber = @LastNumber + 1;
                SET @VoucherNo =
                    COALESCE(@Prefix,N'') +
                    CASE WHEN NULLIF(@Prefix,N'') IS NOT NULL AND NULLIF(@Separator,N'') IS NOT NULL THEN @Separator ELSE N'' END +
                    CONVERT(NVARCHAR(30),@NextNumber) +
                    CASE WHEN NULLIF(@Suffix,N'') IS NOT NULL AND NULLIF(@Separator,N'') IS NOT NULL THEN @Separator ELSE N'' END +
                    COALESCE(@Suffix,N'');

                IF NOT EXISTS
                (
                    SELECT 1 FROM dbo.Vouchers WITH (UPDLOCK, HOLDLOCK)
                    WHERE VoucherTypeId = @VoucherTypeId
                      AND SeriesId = @SeriesId
                      AND FinancialYearKey = @FinancialYearKey
                      AND VoucherNo = @VoucherNo
                )
                    BREAK;

                SET @LastNumber = @NextNumber;
                SET @Attempt += 1;
            END;

            IF @Attempt >= @MaxAttempts
                THROW 51109, 'Could not find an unused voucher number within the allocation limit.', 1;

            UPDATE dbo.VoucherSeriesCounters
            SET LastNumber = @NextNumber,
                UpdatedAtUtc = SYSUTCDATETIME()
            WHERE SeriesId = @SeriesId
              AND FinancialYearKey = @FinancialYearKey;
        END;

        INSERT INTO dbo.Vouchers
        (
            VoucherTypeId, SeriesId, FinancialYearKey, VoucherNo,
            VoucherNumberNumeric, VoucherDate, DocumentDate, DueDate,
            VoucherStatus, PartyAccountId, SalePurchaseTypeId,
            PlaceOfSupplyStateCode, Narration, CreatedBy
        )
        VALUES
        (
            @VoucherTypeId, @SeriesId, @FinancialYearKey, @VoucherNo,
            CASE WHEN @ManualVoucherNo IS NULL THEN @NextNumber ELSE TRY_CONVERT(BIGINT,@VoucherNo) END,
            @VoucherDate, @DocumentDate, @DueDate,
            'DRAFT', @PartyAccountId, @SalePurchaseTypeId,
            @PlaceOfSupplyStateCode, @Narration, @Actor
        );

        SET @VoucherId = CONVERT(BIGINT,SCOPE_IDENTITY());
        SET @AllocatedVoucherNo = @VoucherNo;

        INSERT INTO dbo.AuditTrailLogs
        (
            EventType, EntityType, EntityId, VoucherId,
            ActorUserName, Reason, AfterData
        )
        VALUES
        (
            'SAVE_DRAFT', 'VOUCHER', CONVERT(NVARCHAR(100),@VoucherId), @VoucherId,
            @Actor, N'New draft voucher header saved with number allocation.',
            (SELECT @VoucherId AS VoucherId, @VoucherNo AS VoucherNo,
                    @VoucherTypeId AS VoucherTypeId, @SeriesId AS SeriesId,
                    @FinancialYearKey AS FinancialYearKey, @VoucherDate AS VoucherDate,
                    'DRAFT' AS VoucherStatus FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)
        );

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

IF NOT EXISTS (SELECT 1 FROM dbo.AccountingProSchemaVersion WHERE MigrationId=N'010A_DraftSaveAndNumbering')
BEGIN
    INSERT INTO dbo.AccountingProSchemaVersion(MigrationId, Description)
    VALUES(N'010A_DraftSaveAndNumbering',
           N'Create controlled draft voucher header save and FY number allocation procedure');
END;
GO

/* Procedure deployment verification */
SELECT
    SCHEMA_NAME(p.schema_id) AS SchemaName,
    p.name AS ProcedureName,
    p.create_date AS CreatedAt,
    p.modify_date AS ModifiedAt
FROM sys.procedures AS p
WHERE p.name = N'usp_SaveVoucherDraftHeader';
GO

SELECT MigrationId, Description, AppliedAtUtc
FROM dbo.AccountingProSchemaVersion
WHERE MigrationId BETWEEN N'001_CoreMasters' AND N'009_IndexesAndConstraints'
ORDER BY AppliedAtUtc;
GO
