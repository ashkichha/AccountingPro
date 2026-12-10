/*
 AccountingPro - Migration 010C: Voucher Draft Details
 Status: PROPOSED / TEST ONLY / NOT PRODUCTION APPROVED
 Target: SQL Server 2016+
 Prerequisites: Migrations 001-009 and procedures 010A, 010B.

 Purpose:
 - Atomically replace draft voucher item and Bill Sundry lines from JSON arrays.
 - Insert/update one transport-detail row when supplied.
 - Enforce draft-only writes and optimistic concurrency using Vouchers.RowVer.
 - Refresh the header RowVer so concurrent clients detect detail changes.

 Contract:
 - @ItemsJson and @BillSundriesJson must be JSON arrays. Use [] to clear a collection.
 - @TransportJson: NULL means leave transport details unchanged; {} means delete them;
   a JSON object means replace the single transport-detail record.
 - Amounts/rates are supplied by the application after tax calculation and line rounding.
   This procedure persists snapshots; it does not calculate GST or totals.
 - Header totals are intentionally not recalculated here; a later calculation/validation
   procedure must reconcile them before posting.
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO
IF DB_NAME() = N'master'
    THROW 51080, 'Run in the Company-FY operational database, not master.', 1;
GO
IF OBJECT_ID(N'dbo.AccountingProSchemaVersion',N'U') IS NULL
    THROW 51079, 'Schema version table missing; apply Migration 001.', 1;
GO
IF NOT EXISTS (SELECT 1 FROM dbo.AccountingProSchemaVersion WHERE MigrationId=N'010A_DraftSaveAndNumbering')
 OR NOT EXISTS (SELECT 1 FROM dbo.AccountingProSchemaVersion WHERE MigrationId=N'010B_DraftEditAndCancel')
    THROW 51078, 'Apply migrations 010A and 010B first.', 1;
GO
IF OBJECT_ID(N'dbo.Vouchers',N'U') IS NULL
 OR OBJECT_ID(N'dbo.VoucherItems',N'U') IS NULL
 OR OBJECT_ID(N'dbo.VoucherBillSundries',N'U') IS NULL
 OR OBJECT_ID(N'dbo.VoucherTransportDetails',N'U') IS NULL
 OR OBJECT_ID(N'dbo.AuditTrailLogs',N'U') IS NULL
    THROW 51081, 'Required voucher/audit tables are missing; apply migrations 006 and 008.', 1;
GO
CREATE OR ALTER PROCEDURE dbo.usp_SaveVoucherDraftDetails
    @VoucherId BIGINT,
    @ExpectedRowVer BINARY(8),
    @ItemsJson NVARCHAR(MAX),
    @BillSundriesJson NVARCHAR(MAX),
    @TransportJson NVARCHAR(MAX) = NULL,
    @UserName NVARCHAR(128) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF @VoucherId IS NULL OR @VoucherId <= 0
        THROW 51082, 'A valid VoucherId is required.', 1;
    IF @ExpectedRowVer IS NULL
        THROW 51083, 'Expected RowVer is required for concurrency control.', 1;
    IF @ItemsJson IS NULL OR ISJSON(@ItemsJson) <> 1 OR LEFT(LTRIM(@ItemsJson),1) <> N'['
        THROW 51084, '@ItemsJson must be a valid JSON array.', 1;
    IF @BillSundriesJson IS NULL OR ISJSON(@BillSundriesJson) <> 1 OR LEFT(LTRIM(@BillSundriesJson),1) <> N'['
        THROW 51085, '@BillSundriesJson must be a valid JSON array.', 1;
    IF @TransportJson IS NOT NULL AND
       (ISJSON(@TransportJson) <> 1 OR LEFT(LTRIM(@TransportJson),1) <> N'{')
        THROW 51086, '@TransportJson must be NULL or a valid JSON object.', 1;

    SET @UserName = COALESCE(NULLIF(LTRIM(RTRIM(@UserName)),N''), ORIGINAL_LOGIN());

    BEGIN TRY
      BEGIN TRANSACTION;

      DECLARE @CurrentRowVer BINARY(8), @Status VARCHAR(12);
      SELECT @CurrentRowVer = RowVer, @Status = VoucherStatus
      FROM dbo.Vouchers WITH (UPDLOCK, HOLDLOCK)
      WHERE VoucherId = @VoucherId;

      IF @CurrentRowVer IS NULL
          THROW 51087, 'Voucher not found.', 1;
      IF @Status <> 'DRAFT'
          THROW 51088, 'Only DRAFT vouchers can have details changed.', 1;
      IF @CurrentRowVer <> @ExpectedRowVer
          THROW 51089, 'Voucher was changed by another user. Reload before saving.', 1;

      DECLARE @Items TABLE
      (
        [LineNo] INT NOT NULL, ItemId INT NOT NULL, WarehouseId INT NULL, UnitId INT NOT NULL,
        Description NVARCHAR(300) NULL, HsnSacCode NVARCHAR(20) NULL,
        Quantity DECIMAL(19,4) NOT NULL, UnitConversionFactor DECIMAL(19,8) NOT NULL,
        BaseQuantity DECIMAL(19,4) NOT NULL, UnitPrice DECIMAL(19,4) NOT NULL,
        GrossAmount DECIMAL(19,2) NOT NULL, DiscountPercent DECIMAL(9,4) NOT NULL,
        DiscountAmount DECIMAL(19,2) NOT NULL, TaxableValue DECIMAL(19,2) NOT NULL,
        TaxCategoryId INT NULL, AppliedTaxSlabId BIGINT NULL,
        AppliedGstRate DECIMAL(9,4) NOT NULL, AppliedCessRate DECIMAL(9,4) NOT NULL,
        CgstRate DECIMAL(9,4) NOT NULL, SgstRate DECIMAL(9,4) NOT NULL,
        IgstRate DECIMAL(9,4) NOT NULL, CessAmount DECIMAL(19,2) NOT NULL,
        CgstAmount DECIMAL(19,2) NOT NULL, SgstAmount DECIMAL(19,2) NOT NULL,
        IgstAmount DECIMAL(19,2) NOT NULL, LineTotal DECIMAL(19,2) NOT NULL,
        IsService BIT NOT NULL
      );

      INSERT @Items
      SELECT * FROM OPENJSON(@ItemsJson) WITH
      (
        [LineNo] INT '$.lineNo', ItemId INT '$.itemId', WarehouseId INT '$.warehouseId',
        UnitId INT '$.unitId', Description NVARCHAR(300) '$.description',
        HsnSacCode NVARCHAR(20) '$.hsnSacCode', Quantity DECIMAL(19,4) '$.quantity',
        UnitConversionFactor DECIMAL(19,8) '$.unitConversionFactor',
        BaseQuantity DECIMAL(19,4) '$.baseQuantity', UnitPrice DECIMAL(19,4) '$.unitPrice',
        GrossAmount DECIMAL(19,2) '$.grossAmount', DiscountPercent DECIMAL(9,4) '$.discountPercent',
        DiscountAmount DECIMAL(19,2) '$.discountAmount', TaxableValue DECIMAL(19,2) '$.taxableValue',
        TaxCategoryId INT '$.taxCategoryId', AppliedTaxSlabId BIGINT '$.appliedTaxSlabId',
        AppliedGstRate DECIMAL(9,4) '$.appliedGstRate', AppliedCessRate DECIMAL(9,4) '$.appliedCessRate',
        CgstRate DECIMAL(9,4) '$.cgstRate', SgstRate DECIMAL(9,4) '$.sgstRate',
        IgstRate DECIMAL(9,4) '$.igstRate', CessAmount DECIMAL(19,2) '$.cessAmount',
        CgstAmount DECIMAL(19,2) '$.cgstAmount', SgstAmount DECIMAL(19,2) '$.sgstAmount',
        IgstAmount DECIMAL(19,2) '$.igstAmount', LineTotal DECIMAL(19,2) '$.lineTotal',
        IsService BIT '$.isService'
      );

      IF EXISTS (SELECT 1 FROM @Items WHERE [LineNo] IS NULL OR ItemId IS NULL OR UnitId IS NULL
          OR Quantity IS NULL OR UnitConversionFactor IS NULL OR BaseQuantity IS NULL
          OR UnitPrice IS NULL OR GrossAmount IS NULL OR DiscountPercent IS NULL
          OR DiscountAmount IS NULL OR TaxableValue IS NULL OR AppliedGstRate IS NULL
          OR AppliedCessRate IS NULL OR CgstRate IS NULL OR SgstRate IS NULL OR IgstRate IS NULL
          OR CessAmount IS NULL OR CgstAmount IS NULL OR SgstAmount IS NULL OR IgstAmount IS NULL
          OR LineTotal IS NULL OR IsService IS NULL)
          THROW 51090, 'One or more item JSON properties are missing or invalid.', 1;
      IF EXISTS (SELECT 1 FROM @Items WHERE [LineNo] <= 0 OR Quantity <= 0 OR BaseQuantity <= 0
          OR UnitConversionFactor <= 0 OR UnitPrice < 0 OR GrossAmount < 0 OR DiscountPercent NOT BETWEEN 0 AND 100
          OR DiscountAmount < 0 OR TaxableValue < 0 OR AppliedGstRate < 0 OR AppliedCessRate < 0
          OR CgstRate < 0 OR SgstRate < 0 OR IgstRate < 0 OR CessAmount < 0 OR CgstAmount < 0
          OR SgstAmount < 0 OR IgstAmount < 0 OR LineTotal < 0)
          THROW 51091, 'Item detail contains an out-of-range value.', 1;
      IF EXISTS (SELECT [LineNo] FROM @Items GROUP BY [LineNo] HAVING COUNT(*) > 1)
          THROW 51092, 'Duplicate item LineNo values are not allowed.', 1;

      DECLARE @Sundries TABLE
      (
        [LineNo] INT NOT NULL, BillSundryId INT NOT NULL, SundryNameSnapshot NVARCHAR(120) NOT NULL,
        CalculationMethod VARCHAR(12) NOT NULL, CalculationBase VARCHAR(24) NOT NULL,
        Rate DECIMAL(19,4) NULL, Amount DECIMAL(19,2) NOT NULL, IsDeduction BIT NOT NULL,
        AffectsTaxableValue BIT NOT NULL, TaxTreatment VARCHAR(15) NOT NULL,
        AppliedGstRate DECIMAL(9,4) NOT NULL, AppliedCessRate DECIMAL(9,4) NOT NULL,
        TaxableValue DECIMAL(19,2) NOT NULL, CgstAmount DECIMAL(19,2) NOT NULL,
        SgstAmount DECIMAL(19,2) NOT NULL, IgstAmount DECIMAL(19,2) NOT NULL,
        CessAmount DECIMAL(19,2) NOT NULL, LineTotal DECIMAL(19,2) NOT NULL
      );
      INSERT @Sundries
      SELECT * FROM OPENJSON(@BillSundriesJson) WITH
      (
        [LineNo] INT '$.lineNo', BillSundryId INT '$.billSundryId',
        SundryNameSnapshot NVARCHAR(120) '$.sundryNameSnapshot',
        CalculationMethod VARCHAR(12) '$.calculationMethod',
        CalculationBase VARCHAR(24) '$.calculationBase', Rate DECIMAL(19,4) '$.rate',
        Amount DECIMAL(19,2) '$.amount', IsDeduction BIT '$.isDeduction',
        AffectsTaxableValue BIT '$.affectsTaxableValue', TaxTreatment VARCHAR(15) '$.taxTreatment',
        AppliedGstRate DECIMAL(9,4) '$.appliedGstRate', AppliedCessRate DECIMAL(9,4) '$.appliedCessRate',
        TaxableValue DECIMAL(19,2) '$.taxableValue', CgstAmount DECIMAL(19,2) '$.cgstAmount',
        SgstAmount DECIMAL(19,2) '$.sgstAmount', IgstAmount DECIMAL(19,2) '$.igstAmount',
        CessAmount DECIMAL(19,2) '$.cessAmount', LineTotal DECIMAL(19,2) '$.lineTotal'
      );
      IF EXISTS (SELECT 1 FROM @Sundries WHERE [LineNo] IS NULL OR BillSundryId IS NULL
          OR SundryNameSnapshot IS NULL OR CalculationMethod IS NULL OR CalculationBase IS NULL
          OR Amount IS NULL OR IsDeduction IS NULL OR AffectsTaxableValue IS NULL OR TaxTreatment IS NULL
          OR AppliedGstRate IS NULL OR AppliedCessRate IS NULL OR TaxableValue IS NULL
          OR CgstAmount IS NULL OR SgstAmount IS NULL OR IgstAmount IS NULL OR CessAmount IS NULL OR LineTotal IS NULL)
          THROW 51093, 'One or more Bill Sundry JSON properties are missing or invalid.', 1;
      IF EXISTS (SELECT 1 FROM @Sundries WHERE [LineNo] <= 0 OR Amount < 0 OR TaxableValue < 0
          OR AppliedGstRate < 0 OR AppliedCessRate < 0 OR CgstAmount < 0 OR SgstAmount < 0
          OR IgstAmount < 0 OR CessAmount < 0 OR LineTotal < 0
          OR CalculationMethod NOT IN('FIXED','PERCENT')
          OR TaxTreatment NOT IN('TAXABLE','EXEMPT','NIL','NON_GST'))
          THROW 51094, 'Bill Sundry detail contains an out-of-range or unsupported value.', 1;
      IF EXISTS (SELECT [LineNo] FROM @Sundries GROUP BY [LineNo] HAVING COUNT(*) > 1)
          THROW 51095, 'Duplicate Bill Sundry LineNo values are not allowed.', 1;

      DELETE FROM dbo.VoucherItems WHERE VoucherId = @VoucherId;
      INSERT dbo.VoucherItems
      (VoucherId,[LineNo],ItemId,WarehouseId,UnitId,Description,HsnSacCode,Quantity,
       UnitConversionFactor,BaseQuantity,UnitPrice,GrossAmount,DiscountPercent,DiscountAmount,
       TaxableValue,TaxCategoryId,AppliedTaxSlabId,AppliedGstRate,AppliedCessRate,CgstRate,
       SgstRate,IgstRate,CessAmount,CgstAmount,SgstAmount,IgstAmount,LineTotal,IsService)
      SELECT @VoucherId,[LineNo],ItemId,WarehouseId,UnitId,Description,HsnSacCode,Quantity,
       UnitConversionFactor,BaseQuantity,UnitPrice,GrossAmount,DiscountPercent,DiscountAmount,
       TaxableValue,TaxCategoryId,AppliedTaxSlabId,AppliedGstRate,AppliedCessRate,CgstRate,
       SgstRate,IgstRate,CessAmount,CgstAmount,SgstAmount,IgstAmount,LineTotal,IsService
      FROM @Items;

      DELETE FROM dbo.VoucherBillSundries WHERE VoucherId = @VoucherId;
      INSERT dbo.VoucherBillSundries
      (VoucherId,[LineNo],BillSundryId,SundryNameSnapshot,CalculationMethod,CalculationBase,Rate,
       Amount,IsDeduction,AffectsTaxableValue,TaxTreatment,AppliedGstRate,AppliedCessRate,
       TaxableValue,CgstAmount,SgstAmount,IgstAmount,CessAmount,LineTotal)
      SELECT @VoucherId,[LineNo],BillSundryId,SundryNameSnapshot,CalculationMethod,CalculationBase,Rate,
       Amount,IsDeduction,AffectsTaxableValue,TaxTreatment,AppliedGstRate,AppliedCessRate,
       TaxableValue,CgstAmount,SgstAmount,IgstAmount,CessAmount,LineTotal
      FROM @Sundries;

      IF @TransportJson IS NOT NULL
      BEGIN
        IF LTRIM(RTRIM(@TransportJson)) = N'{}'
          DELETE FROM dbo.VoucherTransportDetails WHERE VoucherId = @VoucherId;
        ELSE
        BEGIN
          DECLARE @Transport TABLE
          (
            TransporterName NVARCHAR(150) NULL, TransporterGstin VARCHAR(15) NULL,
            TransporterDocumentNo NVARCHAR(50) NULL, TransporterDocumentDate DATE NULL,
            VehicleNumber NVARCHAR(20) NULL, DistanceKm DECIMAL(10,2) NULL,
            EWayBillNumber NVARCHAR(20) NULL, EWayBillDate DATETIME2(0) NULL,
            Irn NVARCHAR(100) NULL, AckNumber NVARCHAR(50) NULL, AckDate DATETIME2(0) NULL
          );
          INSERT @Transport
          SELECT * FROM OPENJSON(@TransportJson) WITH
          (
            TransporterName NVARCHAR(150) '$.transporterName', TransporterGstin VARCHAR(15) '$.transporterGstin',
            TransporterDocumentNo NVARCHAR(50) '$.transporterDocumentNo',
            TransporterDocumentDate DATE '$.transporterDocumentDate', VehicleNumber NVARCHAR(20) '$.vehicleNumber',
            DistanceKm DECIMAL(10,2) '$.distanceKm', EWayBillNumber NVARCHAR(20) '$.eWayBillNumber',
            EWayBillDate DATETIME2(0) '$.eWayBillDate', Irn NVARCHAR(100) '$.irn',
            AckNumber NVARCHAR(50) '$.ackNumber', AckDate DATETIME2(0) '$.ackDate'
          );
          IF (SELECT COUNT(*) FROM @Transport) <> 1
              THROW 51096, 'TransportJson must describe exactly one transport-detail object.', 1;
          IF EXISTS (SELECT 1 FROM @Transport WHERE DistanceKm < 0)
              THROW 51097, 'DistanceKm cannot be negative.', 1;
          DELETE FROM dbo.VoucherTransportDetails WHERE VoucherId = @VoucherId;
          INSERT dbo.VoucherTransportDetails
          (VoucherId,TransporterName,TransporterGstin,TransporterDocumentNo,TransporterDocumentDate,
           VehicleNumber,DistanceKm,EWayBillNumber,EWayBillDate,Irn,AckNumber,AckDate)
          SELECT @VoucherId,TransporterName,TransporterGstin,TransporterDocumentNo,TransporterDocumentDate,
           VehicleNumber,DistanceKm,EWayBillNumber,EWayBillDate,Irn,AckNumber,AckDate FROM @Transport;
        END
      END;

      UPDATE dbo.Vouchers
        SET UpdatedAtUtc = SYSUTCDATETIME(), UpdatedBy = @UserName
      WHERE VoucherId = @VoucherId;

      INSERT dbo.AuditTrailLogs
      (EventType,EntityType,EntityId,VoucherId,ActorUserName,Reason,AfterData)
      VALUES
      ('UPDATE',N'VOUCHER_DETAILS',CONVERT(NVARCHAR(100),@VoucherId),@VoucherId,@UserName,
       N'Saved draft voucher detail collections.',
       (SELECT @VoucherId AS VoucherId,
               (SELECT COUNT(*) FROM @Items) AS ItemLineCount,
               (SELECT COUNT(*) FROM @Sundries) AS BillSundryLineCount,
               CASE WHEN @TransportJson IS NULL THEN N'UNCHANGED'
                    WHEN LTRIM(RTRIM(@TransportJson))=N'{}' THEN N'DELETED'
                    ELSE N'REPLACED' END AS TransportAction
        FOR JSON PATH, WITHOUT_ARRAY_WRAPPER));

      COMMIT TRANSACTION;

      SELECT VoucherId, VoucherNo, VoucherStatus, RowVer
      FROM dbo.Vouchers WHERE VoucherId = @VoucherId;
    END TRY
    BEGIN CATCH
      IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
      THROW;
    END CATCH;
END;
GO

IF NOT EXISTS (SELECT 1 FROM dbo.AccountingProSchemaVersion WHERE MigrationId=N'010C_DraftDetails')
BEGIN
    INSERT dbo.AccountingProSchemaVersion(MigrationId,Description)
    VALUES(N'010C_DraftDetails',N'Add atomic draft detail persistence for voucher items, Bill Sundries and transport details');
END;
GO

/* Deployment verification */
SELECT SCHEMA_NAME(schema_id) AS SchemaName, name AS ProcedureName,
       create_date AS CreatedAt, modify_date AS ModifiedAt
FROM sys.procedures
WHERE name = N'usp_SaveVoucherDraftDetails' AND schema_id = SCHEMA_ID(N'dbo');
GO
SELECT MigrationId,Description,AppliedAtUtc,AppliedBy
FROM dbo.AccountingProSchemaVersion WHERE MigrationId=N'010C_DraftDetails';
GO
