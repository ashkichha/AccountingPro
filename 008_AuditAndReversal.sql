/*
    AccountingPro Operational Database - Migration 008_AuditAndReversal.sql
    Status: PROPOSED / NOT PRODUCTION APPROVED
    Target: SQL Server 2016+

    Prerequisites: Migrations 001 through 007 must be applied.

    Purpose:
      - Add append-oriented audit event storage.
      - Record the controlled relationship between an original voucher and its
        compensating reversal voucher.

    Important:
      - This migration creates tables, constraints and indexes only.
      - It does not implement reversal/posting procedures or enforce append-only
        permissions. Those are part of the later transaction-engine work.
      - The original voucher is not deleted or rewritten when reversed.
*/

SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

IF DB_NAME() = N'master'
    THROW 50800, 'Run this migration in the Company-FY operational database, not master.', 1;
GO

IF OBJECT_ID(N'dbo.AccountingProSchemaVersion', N'U') IS NULL
    THROW 50801, 'Schema version table missing; apply Migration 001 first.', 1;
GO

IF NOT EXISTS (SELECT 1 FROM dbo.AccountingProSchemaVersion WHERE MigrationId = N'001_CoreMasters')
 OR NOT EXISTS (SELECT 1 FROM dbo.AccountingProSchemaVersion WHERE MigrationId = N'002_MasterExtensions')
 OR NOT EXISTS (SELECT 1 FROM dbo.AccountingProSchemaVersion WHERE MigrationId = N'003_TaxConfiguration')
 OR NOT EXISTS (SELECT 1 FROM dbo.AccountingProSchemaVersion WHERE MigrationId = N'004_VoucherConfiguration')
 OR NOT EXISTS (SELECT 1 FROM dbo.AccountingProSchemaVersion WHERE MigrationId = N'005_StockEngine')
 OR NOT EXISTS (SELECT 1 FROM dbo.AccountingProSchemaVersion WHERE MigrationId = N'006_VoucherTransactions')
 OR NOT EXISTS (SELECT 1 FROM dbo.AccountingProSchemaVersion WHERE MigrationId = N'007_BillReferences')
    THROW 50802, 'Migrations 001 through 007 must all be applied first.', 1;
GO

IF EXISTS (SELECT 1 FROM dbo.AccountingProSchemaVersion WHERE MigrationId = N'008_AuditAndReversal')
    THROW 50803, 'Migration 008_AuditAndReversal is already recorded as applied.', 1;
GO

IF OBJECT_ID(N'dbo.Vouchers', N'U') IS NULL
   OR OBJECT_ID(N'dbo.BillReferences', N'U') IS NULL
   OR OBJECT_ID(N'dbo.BillReferenceAllocations', N'U') IS NULL
    THROW 50804, 'Required transaction or bill-reference tables are missing.', 1;
GO

BEGIN TRY
    BEGIN TRANSACTION;

    CREATE TABLE dbo.AuditTrailLogs
    (
        AuditTrailLogId BIGINT IDENTITY(1,1) NOT NULL
            CONSTRAINT PK_AuditTrailLogs PRIMARY KEY,
        EventAtUtc DATETIME2(3) NOT NULL
            CONSTRAINT DF_AuditTrailLogs_EventAtUtc DEFAULT SYSUTCDATETIME(),
        EventType VARCHAR(30) NOT NULL,
        EntityType VARCHAR(50) NOT NULL,
        EntityId NVARCHAR(100) NOT NULL,
        VoucherId BIGINT NULL,
        ActorUserName NVARCHAR(128) NOT NULL
            CONSTRAINT DF_AuditTrailLogs_ActorUserName DEFAULT ORIGINAL_LOGIN(),
        ActorApplication NVARCHAR(128) NULL,
        MachineName NVARCHAR(128) NULL,
        Reason NVARCHAR(500) NULL,
        BeforeData NVARCHAR(MAX) NULL,
        AfterData NVARCHAR(MAX) NULL,
        CorrelationId UNIQUEIDENTIFIER NULL,
        CreatedAtUtc DATETIME2(3) NOT NULL
            CONSTRAINT DF_AuditTrailLogs_CreatedAtUtc DEFAULT SYSUTCDATETIME(),

        CONSTRAINT FK_AuditTrailLogs_Voucher
            FOREIGN KEY (VoucherId) REFERENCES dbo.Vouchers(VoucherId),
        CONSTRAINT CK_AuditTrailLogs_EventType
            CHECK (EventType IN
                ('CREATE','UPDATE','DELETE','SAVE_DRAFT','POST','CANCEL',
                 'REVERSE','ALLOCATE','UNALLOCATE','LOGIN','LOGOUT','SECURITY')),
        CONSTRAINT CK_AuditTrailLogs_EntityType
            CHECK (LEN(LTRIM(RTRIM(EntityType))) > 0),
        CONSTRAINT CK_AuditTrailLogs_EntityId
            CHECK (LEN(LTRIM(RTRIM(EntityId))) > 0),
        CONSTRAINT CK_AuditTrailLogs_BeforeJson
            CHECK (BeforeData IS NULL OR ISJSON(BeforeData) = 1),
        CONSTRAINT CK_AuditTrailLogs_AfterJson
            CHECK (AfterData IS NULL OR ISJSON(AfterData) = 1)
    );

    CREATE INDEX IX_AuditTrailLogs_Entity_Time
        ON dbo.AuditTrailLogs(EntityType, EntityId, EventAtUtc DESC)
        INCLUDE (EventType, ActorUserName, VoucherId);

    CREATE INDEX IX_AuditTrailLogs_Voucher_Time
        ON dbo.AuditTrailLogs(VoucherId, EventAtUtc DESC)
        INCLUDE (EventType, ActorUserName, Reason)
        WHERE VoucherId IS NOT NULL;

    CREATE INDEX IX_AuditTrailLogs_Actor_Time
        ON dbo.AuditTrailLogs(ActorUserName, EventAtUtc DESC)
        INCLUDE (EventType, EntityType, EntityId);

    CREATE TABLE dbo.VoucherReversals
    (
        VoucherReversalId BIGINT IDENTITY(1,1) NOT NULL
            CONSTRAINT PK_VoucherReversals PRIMARY KEY,
        OriginalVoucherId BIGINT NOT NULL,
        ReversalVoucherId BIGINT NOT NULL,
        ReversalReason NVARCHAR(500) NOT NULL,
        ReversedAtUtc DATETIME2(0) NOT NULL
            CONSTRAINT DF_VoucherReversals_ReversedAtUtc DEFAULT SYSUTCDATETIME(),
        ReversedBy NVARCHAR(128) NOT NULL
            CONSTRAINT DF_VoucherReversals_ReversedBy DEFAULT ORIGINAL_LOGIN(),
        AuditTrailLogId BIGINT NULL,

        CONSTRAINT FK_VoucherReversals_OriginalVoucher
            FOREIGN KEY (OriginalVoucherId) REFERENCES dbo.Vouchers(VoucherId),
        CONSTRAINT FK_VoucherReversals_ReversalVoucher
            FOREIGN KEY (ReversalVoucherId) REFERENCES dbo.Vouchers(VoucherId),
        CONSTRAINT FK_VoucherReversals_AuditTrailLog
            FOREIGN KEY (AuditTrailLogId) REFERENCES dbo.AuditTrailLogs(AuditTrailLogId),
        CONSTRAINT CK_VoucherReversals_DifferentVouchers
            CHECK (OriginalVoucherId <> ReversalVoucherId),
        CONSTRAINT CK_VoucherReversals_Reason
            CHECK (LEN(LTRIM(RTRIM(ReversalReason))) > 0)
    );

    /* One original voucher can be reversed at most once. */
    CREATE UNIQUE INDEX UX_VoucherReversals_OriginalVoucher
        ON dbo.VoucherReversals(OriginalVoucherId);

    /* A reversal voucher cannot be reused to reverse multiple originals. */
    CREATE UNIQUE INDEX UX_VoucherReversals_ReversalVoucher
        ON dbo.VoucherReversals(ReversalVoucherId);

    INSERT INTO dbo.AccountingProSchemaVersion(MigrationId, Description)
    VALUES
    (
        N'008_AuditAndReversal',
        N'Create audit trail event storage and original-to-reversal voucher links'
    );

    COMMIT TRANSACTION;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0
        ROLLBACK TRANSACTION;
    THROW;
END CATCH;
GO

/* Verification */
SELECT MigrationId, Description, AppliedAtUtc, AppliedBy
FROM dbo.AccountingProSchemaVersion
WHERE MigrationId = N'008_AuditAndReversal';

SELECT t.name AS TableName, COUNT(c.column_id) AS ColumnCount
FROM sys.tables AS t
INNER JOIN sys.columns AS c ON c.object_id = t.object_id
WHERE t.name IN (N'AuditTrailLogs', N'VoucherReversals')
GROUP BY t.name
ORDER BY t.name;

SELECT
    (SELECT COUNT(*) FROM dbo.AuditTrailLogs) AS AuditTrailLogRows,
    (SELECT COUNT(*) FROM dbo.VoucherReversals) AS VoucherReversalRows;
GO
