/* =====================================================================
   JoPACC EMR - views that feed the Finance and KMBA Power BI reports
   Database : your real reporting database (pick it in SSMS first)   SQL Server 2017+
   Source   : Finance_KPIs_SQL_audited.sql and KPI's Query.sql

   Each view dw.vw_PBI_<Name> returns the columns of one Power BI table.
   Nothing existing is altered: dw.vw_Fin_*, dw.vw_KPI_* and dw.vw_Core_*
   (used by the email procedures) are left as they are.
   Run the whole file once in SSMS. It is safe to run again.
   ===================================================================== */
IF OBJECT_ID(N'dbo.FactTransactions') IS NULL OR OBJECT_ID(N'eccu.FactTable') IS NULL
BEGIN
    RAISERROR(N'Source tables not found. Select the correct database, or create views with the expected names.', 16, 1);
    SET NOEXEC ON;
END;
GO
IF SCHEMA_ID(N'dw') IS NULL EXEC (N'CREATE SCHEMA dw');
GO

/* ---------- Settings (edit the rows, not the views) ---------- */
IF OBJECT_ID(N'dw.PBI_Settings', N'U') IS NULL
BEGIN
    CREATE TABLE dw.PBI_Settings
    (
        ReportMonth  DATE          NULL,      -- NULL = latest closed month that has data
        ChequeFee    DECIMAL(10,2) NOT NULL,  -- per successful cheque
        KpiDebitOnly BIT           NOT NULL   -- KMBA IPS: 0 = every row, 1 = Debit side only
    );
    INSERT INTO dw.PBI_Settings VALUES (NULL, 0.30, 0);
END;
GO
IF OBJECT_ID(N'dw.PBI_EccuFee', N'U') IS NULL
BEGIN
    CREATE TABLE dw.PBI_EccuFee (LookupID INT NOT NULL PRIMARY KEY, FeeJOD DECIMAL(10,2) NOT NULL);
    INSERT INTO dw.PBI_EccuFee VALUES (1, 1.00), (2, 0.60), (3, 0.45), (4, 0.45);  -- CONFIRM WITH FINANCE
END;
GO

CREATE OR ALTER VIEW dw.vw_PBI_Month
AS
SELECT m.ReportMonth,
       DATEADD(MONTH, -1, m.ReportMonth) AS PrevMonth,
       DATEADD(YEAR,  -1, m.ReportMonth) AS LastYearMonth
FROM
(
    SELECT COALESCE(
             (SELECT MAX(DATEFROMPARTS(YEAR(ReportMonth), MONTH(ReportMonth), 1)) FROM dw.PBI_Settings),
             (SELECT DATEFROMPARTS(YEAR(MAX(d.FullDate)), MONTH(MAX(d.FullDate)), 1)
              FROM dbo.DimDate d
              WHERE d.FullDate < DATEFROMPARTS(YEAR(GETDATE()), MONTH(GETDATE()), 1)
                AND (EXISTS (SELECT 1 FROM dbo.FactTransactions t WHERE t.DateKey = d.DateKey)
                  OR EXISTS (SELECT 1 FROM eccu.FactTable e WHERE e.DateKey = d.DateKey)))
           ) AS ReportMonth
) AS m;
GO

/* =====================================================================
   FINANCE
   ===================================================================== */

/* One row per month, participant and fee type. Every Finance view reads this. */
CREATE OR ALTER VIEW dw.vw_PBI_RevenueLines
AS
/* CliQ: debit side only, B2B / B2C / C2B, tariff band by value */
SELECT DATEFROMPARTS(YEAR(d.FullDate), MONTH(d.FullDate), 1) AS MonthStart,
       p.Name AS Participant,
       p.ParticipantType,
       CAST('CliQ' AS VARCHAR(10)) AS [System],
       CAST(CASE tt.TransactionType WHEN 'B2B' THEN 'CliQ B2B fee'
                                    WHEN 'B2C' THEN 'CliQ B2P fee'
                                    ELSE 'CliQ P2B fee' END AS VARCHAR(40)) AS FeeType,
       1 AS SourceID,
       CAST(SUM(COALESCE(f.Fees, 0)) AS DECIMAL(18,2)) AS Amount
FROM dbo.FactTransactions t
JOIN dbo.DimDate d             ON d.DateKey = t.DateKey
JOIN cliq.DimParticipants p    ON p.ParticipantID = t.ParticipantID
JOIN dbo.TransactionType tt    ON tt.TransactionTypeID = t.TransactionTypeID
CROSS JOIN dw.vw_PBI_Month m
OUTER APPLY
(
    SELECT TOP (1) df.Fees
    FROM cliq.DimFees df
    WHERE CHARINDEX('-', df.RangeOfValue) > 0
      AND t.Value BETWEEN
          TRY_CONVERT(DECIMAL(18,2), LTRIM(RTRIM(LEFT(df.RangeOfValue, CHARINDEX('-', df.RangeOfValue) - 1))))
      AND TRY_CONVERT(DECIMAL(18,2), LTRIM(RTRIM(SUBSTRING(df.RangeOfValue, CHARINDEX('-', df.RangeOfValue) + 1, 50))))
    ORDER BY TRY_CONVERT(DECIMAL(18,2), LTRIM(RTRIM(LEFT(df.RangeOfValue, CHARINDEX('-', df.RangeOfValue) - 1)))) DESC
) AS f
WHERE t.Side = 'Debit'
  AND tt.TransactionType IN ('B2B', 'B2C', 'C2B')
  AND DATEFROMPARTS(YEAR(d.FullDate), MONTH(d.FullDate), 1) IN (m.ReportMonth, m.PrevMonth, m.LastYearMonth)
GROUP BY DATEFROMPARTS(YEAR(d.FullDate), MONTH(d.FullDate), 1), p.Name, p.ParticipantType, tt.TransactionType

UNION ALL

/* ECCU: fee per successful cheque */
SELECT DATEFROMPARTS(YEAR(d.FullDate), MONTH(d.FullDate), 1),
       b.OwnerBankName, 'Bank', 'ECCU', 'Cheque fee', 2,
       CAST(SUM(s.ChequeFee) AS DECIMAL(18,2))
FROM eccu.FactTable e
JOIN dbo.DimDate d       ON d.DateKey = e.DateKey
JOIN eccu.DimBanks b     ON b.BankID = e.BankID
CROSS JOIN dw.PBI_Settings s
CROSS JOIN dw.vw_PBI_Month m
WHERE LTRIM(RTRIM(e.Status)) = 'success'
  AND DATEFROMPARTS(YEAR(d.FullDate), MONTH(d.FullDate), 1) IN (m.ReportMonth, m.PrevMonth, m.LastYearMonth)
GROUP BY DATEFROMPARTS(YEAR(d.FullDate), MONTH(d.FullDate), 1), b.OwnerBankName

UNION ALL

/* ECCU: additional service fees */
SELECT DATEFROMPARTS(YEAR(d.FullDate), MONTH(d.FullDate), 1),
       b.OwnerBankName, 'Bank', 'ECCU',
       CASE l.Name WHEN 'Auto Accept'         THEN 'Auto accept'
                   WHEN 'System Subscription' THEN 'System subscription'
                   WHEN 'Session Extension'   THEN 'Session extension'
                   WHEN 'Debit Cap'           THEN 'Debit cap'
                   ELSE l.Name END,
       CASE l.Name WHEN 'Auto Accept'         THEN 3
                   WHEN 'System Subscription' THEN 4
                   WHEN 'Session Extension'   THEN 5
                   WHEN 'Debit Cap'           THEN 6 END,
       CAST(SUM(fee.FeeJOD) AS DECIMAL(18,2))
FROM eccu.FactTable e
JOIN dbo.DimDate d       ON d.DateKey = e.DateKey
JOIN eccu.DimBanks b     ON b.BankID = e.BankID
JOIN eccu.DimLookup l    ON l.ID = e.IDLookup AND l.LookupName = 'FeeType'
JOIN dw.PBI_EccuFee fee  ON fee.LookupID = e.IDLookup
CROSS JOIN dw.vw_PBI_Month m
WHERE DATEFROMPARTS(YEAR(d.FullDate), MONTH(d.FullDate), 1) IN (m.ReportMonth, m.PrevMonth, m.LastYearMonth)
GROUP BY DATEFROMPARTS(YEAR(d.FullDate), MONTH(d.FullDate), 1), b.OwnerBankName, l.Name;
GO

CREATE OR ALTER VIEW dw.vw_PBI_DimParticipant
AS
SELECT CAST(ROW_NUMBER() OVER (ORDER BY ParticipantType, Participant) AS INT) AS ParticipantID,
       Participant, ParticipantType
FROM
(
    SELECT Name AS Participant, ParticipantType FROM cliq.DimParticipants WHERE ParticipantType IN ('Bank', 'mPSP')
    UNION
    SELECT OwnerBankName, 'Bank' FROM eccu.DimBanks
) AS x;
GO

CREATE OR ALTER VIEW dw.vw_PBI_FactRevenue
AS
SELECT p.ParticipantID, r.[System] AS Stream, CAST(SUM(r.Amount) AS DECIMAL(18,2)) AS Amount
FROM dw.vw_PBI_RevenueLines r
JOIN dw.vw_PBI_Month m          ON m.ReportMonth = r.MonthStart
JOIN dw.vw_PBI_DimParticipant p ON p.Participant = r.Participant AND p.ParticipantType = r.ParticipantType
GROUP BY p.ParticipantID, r.[System];
GO

CREATE OR ALTER VIEW dw.vw_PBI_FactRevenuePM
AS
SELECT p.ParticipantID, CAST(SUM(r.Amount) AS DECIMAL(18,2)) AS Amount
FROM dw.vw_PBI_RevenueLines r
JOIN dw.vw_PBI_Month m          ON m.PrevMonth = r.MonthStart
JOIN dw.vw_PBI_DimParticipant p ON p.Participant = r.Participant AND p.ParticipantType = r.ParticipantType
GROUP BY p.ParticipantID;
GO

CREATE OR ALTER VIEW dw.vw_PBI_DimSource
AS
SELECT SourceID, Source, Stream, SortOrder
FROM (VALUES (1, 'CliQ B2B/B2P fee',    'CliQ', 1),
             (2, 'Cheque fee',          'ECCU', 2),
             (3, 'Auto accept',         'ECCU', 3),
             (4, 'System subscription', 'ECCU', 4),
             (5, 'Session extension',   'ECCU', 5),
             (6, 'Debit cap',           'ECCU', 6)) AS v (SourceID, Source, Stream, SortOrder);
GO

CREATE OR ALTER VIEW dw.vw_PBI_FactSourceRevenue
AS
SELECT s.SourceID,
       CAST(COALESCE(SUM(CASE WHEN r.MonthStart = m.ReportMonth THEN r.Amount END), 0) AS DECIMAL(18,2)) AS Amount,
       CAST(COALESCE(SUM(CASE WHEN r.MonthStart = m.PrevMonth   THEN r.Amount END), 0) AS DECIMAL(18,2)) AS AmountPM
FROM dw.vw_PBI_DimSource s
CROSS JOIN dw.vw_PBI_Month m
LEFT JOIN dw.vw_PBI_RevenueLines r
       ON r.SourceID = s.SourceID AND r.ParticipantType IN ('Bank', 'mPSP')
GROUP BY s.SourceID;
GO

/* Top 5 banks of the report month, then everyone else */
CREATE OR ALTER VIEW dw.vw_PBI_DimFlowGroup
AS
WITH ranked AS
(
    SELECT r.Participant,
           CAST(ROW_NUMBER() OVER (ORDER BY SUM(r.Amount) DESC, r.Participant) AS INT) AS rn
    FROM dw.vw_PBI_RevenueLines r
    JOIN dw.vw_PBI_Month m ON m.ReportMonth = r.MonthStart
    WHERE r.ParticipantType = 'Bank'
    GROUP BY r.Participant
)
SELECT rn AS FlowGroupID, Participant AS FlowGroup, rn AS SortOrder
FROM ranked WHERE rn <= 5
UNION ALL
SELECT 6,
       CONCAT('Other ',
              (SELECT COUNT(*) FROM dw.vw_PBI_DimParticipant) - (SELECT COUNT(*) FROM ranked WHERE rn <= 5),
              ' participants'),
       6;
GO

CREATE OR ALTER VIEW dw.vw_PBI_FactFlow
AS
SELECT COALESCE(g.FlowGroupID, 6) AS FlowGroupID,
       r.SourceID,
       CAST(SUM(r.Amount) AS DECIMAL(18,2)) AS Amount
FROM dw.vw_PBI_RevenueLines r
JOIN dw.vw_PBI_Month m ON m.ReportMonth = r.MonthStart
LEFT JOIN dw.vw_PBI_DimFlowGroup g
       ON g.FlowGroup = r.Participant AND r.ParticipantType = 'Bank' AND g.FlowGroupID <= 5
WHERE r.ParticipantType IN ('Bank', 'mPSP')
GROUP BY COALESCE(g.FlowGroupID, 6), r.SourceID;
GO

/* "Where each dinar comes from": replaces the calculated table, no shared-out estimates */
CREATE OR ALTER VIEW dw.vw_PBI_FactFlowSystem
AS
SELECT r.[System],
       r.FeeType AS [Fee type],
       r.Participant AS Payer,
       r.Amount,
       CASE WHEN r.ParticipantType = 'mPSP' THEN 'PSP' ELSE 'Bank' END AS [Payer type],
       CASE WHEN g.FlowGroupID IS NOT NULL THEN r.Participant
            WHEN r.ParticipantType = 'mPSP'
                 THEN CONCAT((SELECT COUNT(*) FROM dw.vw_PBI_DimParticipant WHERE ParticipantType = 'mPSP'), ' PSPs')
            ELSE CONCAT('Other ',
                 (SELECT COUNT(*) FROM dw.vw_PBI_DimParticipant WHERE ParticipantType = 'Bank')
               - (SELECT COUNT(*) FROM dw.vw_PBI_DimFlowGroup WHERE FlowGroupID <= 5), ' banks')
       END AS [Payer group]
FROM dw.vw_PBI_RevenueLines r
JOIN dw.vw_PBI_Month m ON m.ReportMonth = r.MonthStart
LEFT JOIN dw.vw_PBI_DimFlowGroup g
       ON g.FlowGroup = r.Participant AND r.ParticipantType = 'Bank' AND g.FlowGroupID <= 5
WHERE r.ParticipantType IN ('Bank', 'mPSP') AND r.Amount > 0;
GO

CREATE OR ALTER VIEW dw.vw_PBI_ReportPeriod
AS
WITH tot AS
(
    SELECT SUM(CASE WHEN r.MonthStart = m.ReportMonth   THEN r.Amount END) AS Cur,
           SUM(CASE WHEN r.MonthStart = m.LastYearMonth THEN r.Amount END) AS LY
    FROM dw.vw_PBI_RevenueLines r
    CROSS JOIN dw.vw_PBI_Month m
    WHERE r.ParticipantType IN ('Bank', 'mPSP')
)
SELECT CONCAT('Monthly report - ', FORMAT(m.ReportMonth, 'MMMM yyyy', 'en-US')) AS Subtitle,
       FORMAT(m.ReportMonth,   'MMMM yyyy', 'en-US') AS CurrentMonth,
       FORMAT(m.ReportMonth,   'MMMM',      'en-US') AS CurrentMonthName,
       FORMAT(m.PrevMonth,     'MMMM yyyy', 'en-US') AS PriorMonth,
       FORMAT(m.PrevMonth,     'MMMM',      'en-US') AS PriorMonthName,
       FORMAT(m.LastYearMonth, 'MMMM yyyy', 'en-US') AS LYMonth,
       CASE WHEN tot.LY IS NULL THEN 'no data' ELSE 'actual' END AS YoYNote,
       CAST((tot.Cur - tot.LY) / NULLIF(tot.LY, 0) AS FLOAT) AS YoYPct
FROM dw.vw_PBI_Month m
CROSS JOIN tot;
GO

CREATE OR ALTER VIEW dw.vw_PBI_CliQFeeCharging
AS
SELECT SUM(CASE WHEN tt.TransactionType IN ('B2B','B2C','C2B') THEN 1 ELSE 0 END) AS FeeChargingTxns,
       COUNT(*) AS TotalTxns,
       CAST(SUM(CASE WHEN tt.TransactionType IN ('B2B','B2C','C2B') THEN t.Value ELSE 0 END) AS DECIMAL(18,2)) AS FeeChargingValue,
       CAST(SUM(t.Value) AS DECIMAL(18,2)) AS TotalValue
FROM dbo.FactTransactions t
JOIN dbo.DimDate d          ON d.DateKey = t.DateKey
JOIN cliq.DimParticipants p ON p.ParticipantID = t.ParticipantID
JOIN dbo.TransactionType tt ON tt.TransactionTypeID = t.TransactionTypeID
CROSS JOIN dw.vw_PBI_Month m
WHERE t.Side = 'Debit'
  AND tt.TransactionType IN ('B2B','B2C','C2B','C2C')
  AND DATEFROMPARTS(YEAR(d.FullDate), MONTH(d.FullDate), 1) = m.ReportMonth;
GO

/* =====================================================================
   KMBA
   Assumption: ParticipantType Bank = CliQ, mPSP = JoMoPay
   ===================================================================== */
CREATE OR ALTER VIEW dw.vw_PBI_KmbaMonthly
AS
WITH ips AS
(
    SELECT s.ServiceKey,
           DATEFROMPARTS(YEAR(d.FullDate), MONTH(d.FullDate), 1) AS MonthStart,
           COUNT(DISTINCT t.UserID) AS Users,
           COUNT(*) AS Txns,
           SUM(t.Value) AS Val
    FROM dbo.FactTransactions t
    JOIN dbo.DimDate d ON d.DateKey = t.DateKey
    LEFT JOIN cliq.DimParticipants p ON p.ParticipantID = t.ParticipantID
    CROSS JOIN dw.PBI_Settings cfg
    CROSS JOIN dw.vw_PBI_Month m
    CROSS APPLY (VALUES ('IPS'),
                        (CASE p.ParticipantType WHEN 'Bank' THEN 'CLIQ' WHEN 'mPSP' THEN 'JMP' END)) AS s (ServiceKey)
    WHERE s.ServiceKey IS NOT NULL
      AND (cfg.KpiDebitOnly = 0 OR t.Side = 'Debit')
      AND DATEFROMPARTS(YEAR(d.FullDate), MONTH(d.FullDate), 1) IN (m.ReportMonth, m.PrevMonth, m.LastYearMonth)
    GROUP BY s.ServiceKey, DATEFROMPARTS(YEAR(d.FullDate), MONTH(d.FullDate), 1)
),
chq AS
(
    SELECT DATEFROMPARTS(YEAR(d.FullDate), MONTH(d.FullDate), 1) AS MonthStart,
           COUNT(*) AS N,
           SUM(e.Value) AS V,
           SUM(CASE WHEN e.Status = 'Failed' THEN 1 ELSE 0 END) AS RetN,
           SUM(CASE WHEN e.Status = 'Failed' THEN e.Value ELSE 0 END) AS RetV
    FROM eccu.FactTable e
    JOIN dbo.DimDate d ON d.DateKey = e.DateKey
    CROSS JOIN dw.vw_PBI_Month m
    WHERE DATEFROMPARTS(YEAR(d.FullDate), MONTH(d.FullDate), 1) IN (m.ReportMonth, m.PrevMonth, m.LastYearMonth)
    GROUP BY DATEFROMPARTS(YEAR(d.FullDate), MONTH(d.FullDate), 1)
)
SELECT CONCAT(i.ServiceKey, '-', k.Metric) AS KPIKey, i.MonthStart, CAST(k.Val AS FLOAT) AS Value
FROM ips i
CROSS APPLY (VALUES ('USERS', CAST(i.Users AS FLOAT)),
                    ('TXN',   CAST(i.Txns  AS FLOAT)),
                    ('VAL',   CAST(i.Val   AS FLOAT)),
                    ('ATV',   CAST(i.Val   AS FLOAT) / NULLIF(i.Txns, 0))) AS k (Metric, Val)
UNION ALL
SELECT k.KPIKey, c.MonthStart, CAST(k.Val AS FLOAT)
FROM chq c
CROSS APPLY (VALUES ('ECCU-CHQ-N', CAST(c.N    AS FLOAT)),
                    ('ECCU-CHQ-V', CAST(c.V    AS FLOAT)),
                    ('ECCU-RET-N', CAST(c.RetN AS FLOAT)),
                    ('ECCU-RET-V', CAST(c.RetV AS FLOAT))) AS k (KPIKey, Val);
GO

CREATE OR ALTER VIEW dw.vw_PBI_KMBA_KPI
AS
WITH def AS
(
    SELECT * FROM (VALUES
    ('IPS-USERS',  'IPS (Instant Payment)', 1, 'Number of Users',                 1, '',    0),
    ('IPS-TXN',    'IPS (Instant Payment)', 1, 'Number of Transactions',          2, '',    0),
    ('IPS-VAL',    'IPS (Instant Payment)', 1, 'Value of Transactions',           3, 'JOD', 0),
    ('IPS-ATV',    'IPS (Instant Payment)', 1, 'Average Transaction Value (ATV)', 4, 'JOD', 0),
    ('CLIQ-USERS', 'CliQ',    2, 'Number of Users',                 1, '',    0),
    ('CLIQ-TXN',   'CliQ',    2, 'Number of Transactions',          2, '',    0),
    ('CLIQ-VAL',   'CliQ',    2, 'Value of Transactions',           3, 'JOD', 0),
    ('CLIQ-ATV',   'CliQ',    2, 'Average Transaction Value (ATV)', 4, 'JOD', 0),
    ('JMP-USERS',  'JoMoPay', 3, 'Number of Users',                 1, '',    0),
    ('JMP-TXN',    'JoMoPay', 3, 'Number of Transactions',          2, '',    0),
    ('JMP-VAL',    'JoMoPay', 3, 'Value of Transactions',           3, 'JOD', 0),
    ('JMP-ATV',    'JoMoPay', 3, 'Average Transaction Value (ATV)', 4, 'JOD', 0),
    ('ECCU-CHQ-N', 'ECCU',    5, 'Number of Cheques',               1, '',    0),
    ('ECCU-CHQ-V', 'ECCU',    5, 'Value of Cheques',                2, 'JOD', 0),
    ('ECCU-RET-N', 'ECCU',    5, 'Number of Returned Cheques',      3, '',    1),
    ('ECCU-RET-V', 'ECCU',    5, 'Value of Returned Cheques',       4, 'JOD', 1)
    ) AS v (KPIKey, Service, ServiceOrder, Indicator, IndicatorOrder, Unit, LowerIsBetter)
)
SELECT def.KPIKey, def.Service, def.ServiceOrder, def.Indicator, def.IndicatorOrder,
       c.Value,
       CASE WHEN c.Value >= 1000000000 THEN 'B'
            WHEN c.Value >= 1000000    THEN 'M'
            WHEN c.Value >= 1000       THEN 'K'
            ELSE '' END AS Scale,
       CASE WHEN c.Value < 1000 AND def.KPIKey NOT LIKE '%-ATV' THEN '#,0' ELSE '0.00' END AS ValueFormat,
       def.Unit,
       (c.Value - p.Value) / NULLIF(p.Value, 0) AS MoM,
       (c.Value - y.Value) / NULLIF(y.Value, 0) AS YoY,
       def.LowerIsBetter
FROM def
CROSS JOIN dw.vw_PBI_Month m
LEFT JOIN dw.vw_PBI_KmbaMonthly c ON c.KPIKey = def.KPIKey AND c.MonthStart = m.ReportMonth
LEFT JOIN dw.vw_PBI_KmbaMonthly p ON p.KPIKey = def.KPIKey AND p.MonthStart = m.PrevMonth
LEFT JOIN dw.vw_PBI_KmbaMonthly y ON y.KPIKey = def.KPIKey AND y.MonthStart = m.LastYearMonth;
GO

CREATE OR ALTER VIEW dw.vw_PBI_KMBA_Report
AS
SELECT 'Executive MONTHLY Report' AS ReportTitle,
       'KMBA Team' AS TeamName,
       FORMAT(ReportMonth, 'MMM yyyy', 'en-US') AS PeriodLabel,
       CONCAT(N'JOPACC ', NCHAR(183), N' Innovating Digital Financial Solutions') AS Organisation
FROM dw.vw_PBI_Month;
GO

/* Interoperability: no confirmed bank <-> PSP field yet, so the values stay empty.
   Do not fill in mock figures. Send the output of check 6 to complete this view. */
CREATE OR ALTER VIEW dw.vw_PBI_KMBA_Interop
AS
SELECT DirectionKey,
       CASE DirectionKey WHEN 'B2P' THEN CONCAT(N'Banks ', NCHAR(8594), N' PSPs')
                         ELSE CONCAT(N'PSPs ', NCHAR(8594), N' Banks') END AS Direction,
       DirectionOrder,
       CASE DirectionKey WHEN 'B2P' THEN CONCAT(N'CliQ ', NCHAR(8594), N' JoMoPay wallets')
                         ELSE CONCAT(N'JoMoPay wallets ', NCHAR(8594), N' CliQ') END AS RouteDetail,
       CAST(NULL AS FLOAT) AS Transactions_M,
       CAST(NULL AS FLOAT) AS Value_MJOD,
       CAST(NULL AS FLOAT) AS Txn_MoM,
       CAST(NULL AS FLOAT) AS Value_MoM
FROM (VALUES ('B2P', 1), ('P2B', 2)) AS v (DirectionKey, DirectionOrder);
GO
SET NOEXEC OFF;
GO
