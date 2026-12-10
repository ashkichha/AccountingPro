/*
    AccountingPro - Migration 010D
    Draft Voucher Totals Calculation & Validation

    Purpose:
      Recalculate draft voucher header totals from persisted detail snapshots.
      Does NOT recalculate GST rates or tax amounts; those remain the responsibility
      of the application tax engine / saved line snapshots.

    Run in: AccountingPro_Test first.
    SQL Server: 2016+ (CREATE OR ALTER PROCEDURE supported by SQL Server 2016 SP1+).
*/
USE [AccountingPro_Test];
GO

CREATE OR ALTER PROCEDURE dbo.usp_RecalculateDraftVoucherTotals
    @VoucherId       BIGINT,
    @ExpectedRowVer  BINARY(8),
    @UpdatedBy       NVARCHAR(128) = NULL,
    @NewRowVer       BINARY(8) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @Actor NVARCHAR(128) =
        COALESCE(NULLIF(LTRIM(RTRIM(@UpdatedBy)), N''), ORIGINAL_LOGIN());

    DECLARE
        @CurrentStatus VARCHAR(12),
        @BeforeData NVARCHAR(MAX),
        @AfterData NVARCHAR(MAX),
        @LineSubTotal DECIMAL(19,2),
        @DiscountTotal DECIMAL(19,2),
        @TaxableTotal DECIMAL(19,2),
        @CgstTotal DECIMAL(19,2),
        @SgstTotal DECIMAL(19,2),
        @IgstTotal DECIMAL(19,2),
        @CessTotal DECIMAL(19,2),
        @BillSundryTotal DECIMAL(19,2),
        @RoundOff DECIMAL(19,2),
        @GrandTotal DECIMAL(19,2);

    SET @NewRowVer = NULL;

    IF @VoucherId IS NULL OR @ExpectedRowVer IS NULL
        THROW 51300, 'VoucherId and ExpectedRowVer are required.', 1;

    BEGIN TRY
        BEGIN TRANSACTION;

        SELECT
            @CurrentStatus = v.VoucherStatus,
            @BeforeData =
            (
                SELECT v.VoucherId, v.VoucherNo, v.VoucherStatus,
                       v.LineSubTotal, v.DiscountTotal, v.TaxableTotal,
                       v.CgstTotal, v.SgstTotal, v.IgstTotal, v.CessTotal,
                       v.BillSundryTotal, v.RoundOff, v.GrandTotal
                FOR JSON PATH, WITHOUT_ARRAY_WRAPPER
            )
        FROM dbo.Vouchers AS v WITH (UPDLOCK, HOLDLOCK)
        WHERE v.VoucherId = @VoucherId
          AND v.RowVer = @ExpectedRowVer;

        IF @CurrentStatus IS NULL
        BEGIN
            IF NOT EXISTS (SELECT 1 FROM dbo.Vouchers WHERE VoucherId = @VoucherId)
                THROW 51301, 'Voucher does not exist.', 1;

            IF EXISTS (SELECT 1 FROM dbo.Vouchers WHERE VoucherId = @VoucherId AND VoucherStatus <> 'DRAFT')
                THROW 51302, 'Only DRAFT vouchers can have totals recalculated.', 1;

            THROW 51303, 'Draft was changed by another user. Reload it before recalculating totals.', 1;
        END;

        IF @CurrentStatus <> 'DRAFT'
            THROW 51302, 'Only DRAFT vouchers can have totals recalculated.', 1;

        /*
          Header subtotal/discount/tax values are derived from the persisted item rows.
          Bill sundry taxable/tax amounts are included in the corresponding totals.
        */
        SELECT
            @LineSubTotal = COALESCE(SUM(GrossAmount), 0),
            @DiscountTotal = COALESCE(SUM(DiscountAmount), 0),
            @TaxableTotal = COALESCE(SUM(TaxableValue), 0),
            @CgstTotal = COALESCE(SUM(CgstAmount), 0),
            @SgstTotal = COALESCE(SUM(SgstAmount), 0),
            @IgstTotal = COALESCE(SUM(IgstAmount), 0),
            @CessTotal = COALESCE(SUM(CessAmount), 0)
        FROM dbo.VoucherItems
        WHERE VoucherId = @VoucherId;

        SELECT
            @TaxableTotal = @TaxableTotal + COALESCE(SUM(TaxableValue), 0),
            @CgstTotal = @CgstTotal + COALESCE(SUM(CgstAmount), 0),
            @SgstTotal = @SgstTotal + COALESCE(SUM(SgstAmount), 0),
            @IgstTotal = @IgstTotal + COALESCE(SUM(IgstAmount), 0),
            @CessTotal = @CessTotal + COALESCE(SUM(CessAmount), 0),
            @BillSundryTotal = COALESCE(SUM(CASE WHEN IsDeduction = 1 THEN -Amount ELSE Amount END), 0)
        FROM dbo.VoucherBillSundries
        WHERE VoucherId = @VoucherId;

        /* Preserve the draft's explicitly entered round-off value. */
        SELECT @RoundOff = RoundOff
        FROM dbo.Vouchers
        WHERE VoucherId = @VoucherId;

        /*
          GrandTotal is calculated from saved detail line totals, applying the
          sundry deduction sign, plus the preserved round-off amount.
        */
        SELECT @GrandTotal =
            COALESCE((SELECT SUM(LineTotal) FROM dbo.VoucherItems WHERE VoucherId = @VoucherId), 0)
          + COALESCE((SELECT SUM(CASE WHEN IsDeduction = 1 THEN -LineTotal ELSE LineTotal END)
                      FROM dbo.VoucherBillSundries WHERE VoucherId = @VoucherId), 0)
          + COALESCE(@RoundOff, 0);

        SET @LineSubTotal = COALESCE(@LineSubTotal, 0);
        SET @DiscountTotal = COALESCE(@DiscountTotal, 0);
        SET @TaxableTotal = COALESCE(@TaxableTotal, 0);
        SET @CgstTotal = COALESCE(@CgstTotal, 0);
        SET @SgstTotal = COALESCE(@SgstTotal, 0);
        SET @IgstTotal = COALESCE(@IgstTotal, 0);
        SET @CessTotal = COALESCE(@CessTotal, 0);
        SET @BillSundryTotal = COALESCE(@BillSundryTotal, 0);
        SET @RoundOff = COALESCE(@RoundOff, 0);
        SET @GrandTotal = COALESCE(@GrandTotal, 0);

        UPDATE dbo.Vouchers
        SET LineSubTotal = @LineSubTotal,
            DiscountTotal = @DiscountTotal,
            TaxableTotal = @TaxableTotal,
            CgstTotal = @CgstTotal,
            SgstTotal = @SgstTotal,
            IgstTotal = @IgstTotal,
            CessTotal = @CessTotal,
            BillSundryTotal = @BillSundryTotal,
            GrandTotal = @GrandTotal,
            UpdatedAtUtc = SYSUTCDATETIME(),
            UpdatedBy = @Actor
        WHERE VoucherId = @VoucherId
          AND VoucherStatus = 'DRAFT'
          AND RowVer = @ExpectedRowVer;

        IF @@ROWCOUNT <> 1
            THROW 51304, 'Draft totals update lost an optimistic concurrency race.', 1;

        SELECT
            @NewRowVer = v.RowVer,
            @AfterData =
            (
                SELECT v.VoucherId, v.VoucherNo, v.VoucherStatus,
                       v.LineSubTotal, v.DiscountTotal, v.TaxableTotal,
                       v.CgstTotal, v.SgstTotal, v.IgstTotal, v.CessTotal,
                       v.BillSundryTotal, v.RoundOff, v.GrandTotal
                FOR JSON PATH, WITHOUT_ARRAY_WRAPPER
            )
        FROM dbo.Vouchers AS v
        WHERE v.VoucherId = @VoucherId;

        INSERT dbo.AuditTrailLogs
            (EventType, EntityType, EntityId, VoucherId,
             ActorUserName, Reason, BeforeData, AfterData)
        VALUES
            ('UPDATE', 'VOUCHER_TOTALS', CONVERT(NVARCHAR(100), @VoucherId), @VoucherId,
             @Actor, N'Draft voucher totals recalculated from saved detail lines.',
             @BeforeData, @AfterData);

        COMMIT TRANSACTION;

        SELECT
            VoucherId,
            VoucherNo,
            VoucherStatus,
            LineSubTotal,
            DiscountTotal,
            TaxableTotal,
            CgstTotal,
            SgstTotal,
            IgstTotal,
            CessTotal,
            BillSundryTotal,
            RoundOff,
            GrandTotal,
            RowVer
        FROM dbo.Vouchers
        WHERE VoucherId = @VoucherId;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0
            ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

PRINT 'Migration 010D procedure created: dbo.usp_RecalculateDraftVoucherTotals';
GO
