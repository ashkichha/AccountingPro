/*
    AccountingPro Operational DB - Migration 007_BillReferences.sql
    Status: PROPOSED / NOT PRODUCTION APPROVED
    Target: SQL Server 2016+

    Prerequisites:
      Migrations 001_CoreMasters through 006_VoucherTransactions must be applied.

    Purpose:
      Create bill-wise outstanding references and settlement allocations.
      This migration creates tables, constraints and indexes only.
      Posting/allocation procedures and concurrency enforcement are later work.

    Design notes:
      - One source voucher may create one or more bill references.
      - OriginalAmount is immutable transaction history.
      - OutstandingAmount is a controlled balance maintained by posting procedures.
      - Allocation rows record how a settlement voucher adjusts an open reference.
      - Allocation totals and outstanding balances must be validated transactionally
        by the future posting procedures; CHECK constraints alone cannot enforce
        cross-row aggregate limits.
*/

SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

IF DB_NAME() = N'master'
    THROW 50700, 'Run this migration in the Company-FY operational database, not master.', 1;
GO

IF OBJECT_ID(N'dbo.AccountingProSchemaVersion', N'U') IS NULL
    THROW 50701, 'Schema version table missing; apply Migration 001 first.', 1;
GO

IF EXISTS
(
    SELECT 1
    FROM dbo.AccountingProSchemaVersion
    WHERE MigrationId = N'007_BillReferences'
)
    THROW 50702, 'Migration 007_BillReferences is already recorded as applied.', 1;
GO

IF OBJECT_ID(N'dbo.Vouchers', N'U') IS NULL
   OR OBJECT_ID(N'dbo.Accounts', N'U') IS NULL
    THROW 50703, 'Required Vouchers or Accounts table is missing; apply migrations 001-006.', 1;
GO

BEGIN TRY
    BEGIN TRANSACTION;

    CREATE TABLE dbo.BillReferences
    (
        BillReferenceId       BIGINT IDENTITY(1,1) NOT NULL
            CONSTRAINT PK_BillReferences PRIMARY KEY,
        AccountId             INT NOT NULL,
        SourceVoucherId       BIGINT NOT NULL,
        ReferenceNo           NVARCHAR(100) NOT NULL,
        ReferenceType         VARCHAR(15) NOT NULL
            CONSTRAINT DF_BillReferences_ReferenceType DEFAULT ('NEW'),
        ReferenceDate         DATE NOT NULL,
        DueDate               DATE NULL,
        OriginalSide          CHAR(1) NOT NULL,
        OriginalAmount        DECIMAL(19,2) NOT NULL,
        OutstandingAmount     DECIMAL(19,2) NOT NULL,
        ReferenceStatus       VARCHAR(10) NOT NULL
            CONSTRAINT DF_BillReferences_Status DEFAULT ('OPEN'),
        Narration             NVARCHAR(300) NULL,
        CreatedAtUtc          DATETIME2(0) NOT NULL
            CONSTRAINT DF_BillReferences_CreatedAtUtc DEFAULT SYSUTCDATETIME(),
        CreatedBy             NVARCHAR(128) NOT NULL
            CONSTRAINT DF_BillReferences_CreatedBy DEFAULT ORIGINAL_LOGIN(),
        RowVer                ROWVERSION NOT NULL,

        CONSTRAINT FK_BillReferences_Account
            FOREIGN KEY (AccountId) REFERENCES dbo.Accounts(AccountId),
        CONSTRAINT FK_BillReferences_SourceVoucher
            FOREIGN KEY (SourceVoucherId) REFERENCES dbo.Vouchers(VoucherId),
        CONSTRAINT CK_BillReferences_Type
            CHECK (ReferenceType IN ('NEW','ADVANCE','ON_ACCOUNT')),
        CONSTRAINT CK_BillReferences_Side
            CHECK (OriginalSide IN ('D','C')),
        CONSTRAINT CK_BillReferences_Amounts
            CHECK (OriginalAmount > 0 AND OutstandingAmount >= 0
                   AND OutstandingAmount <= OriginalAmount),
        CONSTRAINT CK_BillReferences_Dates
            CHECK (DueDate IS NULL OR DueDate >= ReferenceDate),
        CONSTRAINT CK_BillReferences_Status
            CHECK (ReferenceStatus IN ('OPEN','PARTIAL','CLOSED'))
    );

    CREATE UNIQUE INDEX UX_BillReferences_Source_ReferenceNo
        ON dbo.BillReferences(SourceVoucherId, ReferenceNo);

    CREATE INDEX IX_BillReferences_Account_Status_Date
        ON dbo.BillReferences(AccountId, ReferenceStatus, ReferenceDate)
        INCLUDE (ReferenceNo, DueDate, OriginalSide, OriginalAmount, OutstandingAmount);

    CREATE INDEX IX_BillReferences_DueDate
        ON dbo.BillReferences(DueDate, AccountId)
        INCLUDE (ReferenceNo, ReferenceStatus, OutstandingAmount)
        WHERE ReferenceStatus IN ('OPEN','PARTIAL');

    CREATE TABLE dbo.BillReferenceAllocations
    (
        BillReferenceAllocationId BIGINT IDENTITY(1,1) NOT NULL
            CONSTRAINT PK_BillReferenceAllocations PRIMARY KEY,
        BillReferenceId       BIGINT NOT NULL,
        SettlementVoucherId   BIGINT NOT NULL,
        [AllocationNo]        INT NOT NULL,
        AllocationDate        DATE NOT NULL,
        AllocationSide        CHAR(1) NOT NULL,
        AllocatedAmount       DECIMAL(19,2) NOT NULL,
        Narration             NVARCHAR(300) NULL,
        CreatedAtUtc          DATETIME2(0) NOT NULL
            CONSTRAINT DF_BillReferenceAllocations_CreatedAtUtc DEFAULT SYSUTCDATETIME(),
        CreatedBy             NVARCHAR(128) NOT NULL
            CONSTRAINT DF_BillReferenceAllocations_CreatedBy DEFAULT ORIGINAL_LOGIN(),

        CONSTRAINT FK_BillReferenceAllocations_Reference
            FOREIGN KEY (BillReferenceId) REFERENCES dbo.BillReferences(BillReferenceId),
        CONSTRAINT FK_BillReferenceAllocations_SettlementVoucher
            FOREIGN KEY (SettlementVoucherId) REFERENCES dbo.Vouchers(VoucherId),
        CONSTRAINT UQ_BillReferenceAllocations_VoucherLine
            UNIQUE (SettlementVoucherId, [AllocationNo]),
        CONSTRAINT CK_BillReferenceAllocations_AllocationNo
            CHECK ([AllocationNo] > 0),
        CONSTRAINT CK_BillReferenceAllocations_Side
            CHECK (AllocationSide IN ('D','C')),
        CONSTRAINT CK_BillReferenceAllocations_Amount
            CHECK (AllocatedAmount > 0)
    );

    CREATE INDEX IX_BillReferenceAllocations_Reference
        ON dbo.BillReferenceAllocations(BillReferenceId, AllocationDate)
        INCLUDE (SettlementVoucherId, AllocationSide, AllocatedAmount);

    CREATE INDEX IX_BillReferenceAllocations_SettlementVoucher
        ON dbo.BillReferenceAllocations(SettlementVoucherId)
        INCLUDE (BillReferenceId, AllocationSide, AllocatedAmount);

    INSERT INTO dbo.AccountingProSchemaVersion(MigrationId, Description)
    VALUES
    (
        N'007_BillReferences',
        N'Create bill-wise outstanding references and settlement allocation records'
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
WHERE MigrationId = N'007_BillReferences';

SELECT t.name AS TableName, COUNT(c.column_id) AS ColumnCount
FROM sys.tables AS t
INNER JOIN sys.columns AS c ON c.object_id = t.object_id
WHERE t.name IN (N'BillReferences', N'BillReferenceAllocations')
GROUP BY t.name
ORDER BY t.name;

SELECT
    (SELECT COUNT(*) FROM dbo.BillReferences) AS BillReferenceRows,
    (SELECT COUNT(*) FROM dbo.BillReferenceAllocations) AS BillReferenceAllocationRows;
GO
