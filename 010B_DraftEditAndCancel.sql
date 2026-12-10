/*
    AccountingPro - Migration 010B: Draft Edit and Cancellation
    Status: PROPOSED / TEST ONLY / NOT PRODUCTION APPROVED
    Target: SQL Server 2016+
    Prerequisites: Migrations 001-009 and procedure migration 010A.

    Scope:
      - Update an existing DRAFT voucher header using optimistic concurrency.
      - Cancel a DRAFT voucher without deleting it or releasing its number.
      - Record UPDATE / CANCEL events in AuditTrailLogs in the same transaction.

    Notes:
      - This part updates header fields only. Voucher lines/sundries/transport are
        handled by subsequent 010C procedures.
      - @ExpectedRowVer must be the 8-byte RowVer last read by the client.
      - A cancelled number remains permanently consumed by the retained Vouchers row.
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

IF DB_NAME() = N'master'
    THROW 51200, 'Run this migration in the Company-FY operational database.', 1;
GO
IF OBJECT_ID(N'dbo.Vouchers', N'U') IS NULL
   OR OBJECT_ID(N'dbo.AuditTrailLogs', N'U') IS NULL
   OR OBJECT_ID(N'dbo.AccountingProSchemaVersion', N'U') IS NULL
    THROW 51201, 'Required tables are missing. Apply migrations 001-009 first.', 1;
GO
IF NOT EXISTS (SELECT 1 FROM dbo.AccountingProSchemaVersion WHERE MigrationId=N'010A_DraftSaveAndNumbering')
    THROW 51202, 'Migration 010A must be recorded before applying 010B.', 1;
GO

CREATE OR ALTER PROCEDURE dbo.usp_UpdateVoucherDraftHeader
    @VoucherId              BIGINT,
    @ExpectedRowVer         BINARY(8),
    @VoucherDate            DATE,
    @PartyAccountId         INT = NULL,
    @SalePurchaseTypeId     INT = NULL,
    @DocumentDate           DATE = NULL,
    @DueDate                DATE = NULL,
    @PlaceOfSupplyStateCode CHAR(2) = NULL,
    @Narration              NVARCHAR(1000) = NULL,
    @UpdatedBy              NVARCHAR(128) = NULL,
    @NewRowVer              BINARY(8) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @Actor NVARCHAR(128) = COALESCE(NULLIF(LTRIM(RTRIM(@UpdatedBy)),N''), ORIGINAL_LOGIN());
    DECLARE @VoucherTypeId INT, @RequiresParty BIT, @BeforeData NVARCHAR(MAX), @AfterData NVARCHAR(MAX);

    SET @NewRowVer = NULL;
    IF @VoucherId IS NULL OR @ExpectedRowVer IS NULL OR @VoucherDate IS NULL
        THROW 51210, 'VoucherId, ExpectedRowVer and VoucherDate are required.', 1;
    IF @DueDate IS NOT NULL AND @DueDate < @VoucherDate
        THROW 51211, 'DueDate cannot be earlier than VoucherDate.', 1;

    BEGIN TRY
        BEGIN TRANSACTION;

        SELECT @VoucherTypeId = v.VoucherTypeId,
               @BeforeData = (SELECT v.VoucherId, v.VoucherNo, v.VoucherDate,
                                     v.PartyAccountId, v.SalePurchaseTypeId,
                                     v.DocumentDate, v.DueDate,
                                     v.PlaceOfSupplyStateCode, v.Narration,
                                     v.VoucherStatus
                              FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)
        FROM dbo.Vouchers AS v WITH (UPDLOCK, HOLDLOCK)
        WHERE v.VoucherId = @VoucherId
          AND v.RowVer = @ExpectedRowVer
          AND v.VoucherStatus = 'DRAFT';

        IF @VoucherTypeId IS NULL
        BEGIN
            IF NOT EXISTS (SELECT 1 FROM dbo.Vouchers WHERE VoucherId=@VoucherId)
                THROW 51212, 'Voucher does not exist.', 1;
            IF EXISTS (SELECT 1 FROM dbo.Vouchers WHERE VoucherId=@VoucherId AND VoucherStatus<>'DRAFT')
                THROW 51213, 'Only DRAFT vouchers can be edited.', 1;
            THROW 51214, 'Draft was changed by another user. Reload it before editing.', 1;
        END;

        SELECT @RequiresParty = RequiresParty
        FROM dbo.VoucherTypes
        WHERE VoucherTypeId = @VoucherTypeId AND IsActive = 1;
        IF @RequiresParty = 1 AND @PartyAccountId IS NULL
            THROW 51215, 'This voucher type requires a party account.', 1;

        UPDATE dbo.Vouchers
        SET VoucherDate = @VoucherDate,
            PartyAccountId = @PartyAccountId,
            SalePurchaseTypeId = @SalePurchaseTypeId,
            DocumentDate = @DocumentDate,
            DueDate = @DueDate,
            PlaceOfSupplyStateCode = @PlaceOfSupplyStateCode,
            Narration = @Narration,
            UpdatedAtUtc = SYSUTCDATETIME(),
            UpdatedBy = @Actor
        WHERE VoucherId = @VoucherId
          AND VoucherStatus = 'DRAFT'
          AND RowVer = @ExpectedRowVer;

        IF @@ROWCOUNT <> 1
            THROW 51216, 'Draft update lost an optimistic concurrency race.', 1;

        SELECT @NewRowVer = RowVer,
               @AfterData = (SELECT VoucherId, VoucherNo, VoucherDate,
                                    PartyAccountId, SalePurchaseTypeId,
                                    DocumentDate, DueDate,
                                    PlaceOfSupplyStateCode, Narration,
                                    VoucherStatus
                             FROM dbo.Vouchers WHERE VoucherId=@VoucherId
                             FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)
        FROM dbo.Vouchers WHERE VoucherId=@VoucherId;

        INSERT dbo.AuditTrailLogs(EventType, EntityType, EntityId, VoucherId,
                                  ActorUserName, Reason, BeforeData, AfterData)
        VALUES('UPDATE', 'VOUCHER', CONVERT(NVARCHAR(100),@VoucherId), @VoucherId,
               @Actor, N'Draft voucher header updated.', @BeforeData, @AfterData);

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_CancelVoucherDraft
    @VoucherId       BIGINT,
    @ExpectedRowVer  BINARY(8),
    @CancellationReason NVARCHAR(500),
    @CancelledBy     NVARCHAR(128) = NULL,
    @NewRowVer       BINARY(8) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @Actor NVARCHAR(128) = COALESCE(NULLIF(LTRIM(RTRIM(@CancelledBy)),N''), ORIGINAL_LOGIN());
    DECLARE @BeforeData NVARCHAR(MAX), @AfterData NVARCHAR(MAX);

    SET @NewRowVer = NULL;
    IF @VoucherId IS NULL OR @ExpectedRowVer IS NULL
        THROW 51220, 'VoucherId and ExpectedRowVer are required.', 1;
    IF NULLIF(LTRIM(RTRIM(@CancellationReason)),N'') IS NULL
        THROW 51221, 'Cancellation reason is required.', 1;
    IF LEN(@CancellationReason) > 500
        THROW 51222, 'Cancellation reason cannot exceed 500 characters.', 1;

    BEGIN TRY
        BEGIN TRANSACTION;

        SELECT @BeforeData = (SELECT VoucherId, VoucherNo, VoucherDate,
                                     VoucherStatus, GrandTotal
                              FROM dbo.Vouchers
                              WHERE VoucherId=@VoucherId
                              FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)
        FROM dbo.Vouchers WITH (UPDLOCK, HOLDLOCK)
        WHERE VoucherId=@VoucherId
          AND VoucherStatus='DRAFT'
          AND RowVer=@ExpectedRowVer;

        IF @BeforeData IS NULL
        BEGIN
            IF NOT EXISTS (SELECT 1 FROM dbo.Vouchers WHERE VoucherId=@VoucherId)
                THROW 51223, 'Voucher does not exist.', 1;
            IF EXISTS (SELECT 1 FROM dbo.Vouchers WHERE VoucherId=@VoucherId AND VoucherStatus<>'DRAFT')
                THROW 51224, 'Only DRAFT vouchers can be cancelled by this procedure.', 1;
            THROW 51225, 'Draft was changed by another user. Reload it before cancelling.', 1;
        END;

        UPDATE dbo.Vouchers
        SET VoucherStatus='CANCELLED',
            CancelledAtUtc=SYSUTCDATETIME(),
            CancelledBy=@Actor,
            CancellationReason=LTRIM(RTRIM(@CancellationReason)),
            UpdatedAtUtc=SYSUTCDATETIME(),
            UpdatedBy=@Actor
        WHERE VoucherId=@VoucherId
          AND VoucherStatus='DRAFT'
          AND RowVer=@ExpectedRowVer;

        IF @@ROWCOUNT <> 1
            THROW 51226, 'Draft cancellation lost an optimistic concurrency race.', 1;

        SELECT @NewRowVer=RowVer,
               @AfterData=(SELECT VoucherId, VoucherNo, VoucherDate,
                                  VoucherStatus, CancelledAtUtc, CancelledBy,
                                  CancellationReason
                           FROM dbo.Vouchers WHERE VoucherId=@VoucherId
                           FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)
        FROM dbo.Vouchers WHERE VoucherId=@VoucherId;

        INSERT dbo.AuditTrailLogs(EventType, EntityType, EntityId, VoucherId,
                                  ActorUserName, Reason, BeforeData, AfterData)
        VALUES('CANCEL', 'VOUCHER', CONVERT(NVARCHAR(100),@VoucherId), @VoucherId,
               @Actor, LTRIM(RTRIM(@CancellationReason)), @BeforeData, @AfterData);

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

IF NOT EXISTS (SELECT 1 FROM dbo.AccountingProSchemaVersion WHERE MigrationId=N'010B_DraftEditAndCancel')
BEGIN
    INSERT dbo.AccountingProSchemaVersion(MigrationId, Description)
    VALUES(N'010B_DraftEditAndCancel',
           N'Add optimistic-concurrency draft header update and draft cancellation procedures');
END;
GO

/* Deployment verification */
SELECT SCHEMA_NAME(p.schema_id) AS SchemaName, p.name AS ProcedureName,
       p.create_date AS CreatedAt, p.modify_date AS ModifiedAt
FROM sys.procedures AS p
WHERE p.object_id IN (OBJECT_ID(N'dbo.usp_UpdateVoucherDraftHeader'),
                      OBJECT_ID(N'dbo.usp_CancelVoucherDraft'));
GO
SELECT MigrationId, Description, AppliedAtUtc
FROM dbo.AccountingProSchemaVersion
WHERE MigrationId=N'010B_DraftEditAndCancel';
GO
