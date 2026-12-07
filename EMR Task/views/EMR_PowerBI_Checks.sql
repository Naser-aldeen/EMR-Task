/* Run after EMR_PowerBI_Views.sql, in the same database. Read-only. */
-- 1) Which month will the reports show?
SELECT * FROM dw.vw_PBI_Month;

-- 2) These four totals must be equal
SELECT (SELECT SUM(Amount) FROM dw.vw_PBI_FactRevenue)        AS ByParticipant,
       (SELECT SUM(Amount) FROM dw.vw_PBI_FactSourceRevenue)  AS BySource,
       (SELECT SUM(Amount) FROM dw.vw_PBI_FactFlow)           AS ByFlowGroup,
       (SELECT SUM(Amount) FROM dw.vw_PBI_FactFlowSystem)     AS BySystem;

-- 3) What the reports will show
SELECT p.Participant, p.ParticipantType, f.Stream, f.Amount
FROM dw.vw_PBI_FactRevenue f
JOIN dw.vw_PBI_DimParticipant p ON p.ParticipantID = f.ParticipantID
ORDER BY f.Amount DESC;
SELECT * FROM dw.vw_PBI_CliQFeeCharging;
SELECT * FROM dw.vw_PBI_ReportPeriod;
SELECT * FROM dw.vw_PBI_KMBA_KPI ORDER BY ServiceOrder, IndicatorOrder;

-- 4) Code values the views depend on
SELECT Status, COUNT(*) AS Rows_ FROM eccu.FactTable GROUP BY Status;              -- expect Success / Failed
SELECT Side, COUNT(*) AS Rows_ FROM dbo.FactTransactions GROUP BY Side;            -- expect Debit / Credit
SELECT ParticipantType, COUNT(*) AS Rows_ FROM cliq.DimParticipants GROUP BY ParticipantType; -- Bank / mPSP
SELECT * FROM dbo.TransactionType;                                                 -- B2B, B2C, C2B, C2C
SELECT ID, Name FROM eccu.DimLookup WHERE LookupName = 'FeeType' ORDER BY ID;      -- fee IDs 1-4

-- 5) Bank names found in one system only (possible spelling mismatch)
SELECT c.Name AS CliqOnly, e.OwnerBankName AS EccuOnly
FROM (SELECT Name FROM cliq.DimParticipants WHERE ParticipantType = 'Bank') c
FULL JOIN (SELECT DISTINCT OwnerBankName FROM eccu.DimBanks) e ON e.OwnerBankName = c.Name
WHERE c.Name IS NULL OR e.OwnerBankName IS NULL;

-- 6) Sample rows, to find the field that identifies bank <-> PSP flows
SELECT TOP (20) * FROM dbo.FactTransactions;
