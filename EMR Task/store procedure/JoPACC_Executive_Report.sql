/* =====================================================================
   JoPACC Executive Monthly Report - team emails (Finance + KAMBA)
   Database : EMR_Data        Target: SQL Server 2017+ (STRING_AGG)

   Objects created by this script
     1. dw.vw_KPI_Interoperability      PLACEHOLDER view (illustrative data, see section 1)
     2. dw.usp_Core_EmailBlocks         shared builder: header + Core view + dashboard button + footer
     3. dw.usp_Finance_SummaryEmail     Core view + Total revenue KPI + Revenue by bank + Revenue by PSP
     4. dw.usp_KAMBA_SummaryEmail       Core view + Interoperability chart

   How the email is assembled (both teams)
       [header] -> [Core view] -> [team insights] -> [Open dashboard in Power BI] -> [footer]

   Common parameters of the two team procedures
       @Recipients       semicolon-separated list (required when @Send = 1)
       @Send             0 = return the HTML for preview (default), 1 = send with Database Mail
       @ProfileName      Database Mail profile; NULL = default profile
       @LogoUrl          public https URL of the logo; NULL = text wordmark
       @DashboardUrl     Power BI report URL for the "Open dashboard" button; NULL = no button
       @AttachmentPaths  optional, semicolon-separated SERVER paths (e.g. a PDF export of the
                         Power BI report). Database Mail can only attach files that already exist.

   Notes
       * Core view = identical to the approved Summary_system_v2 design (rolling reporting window).
       * Finance / KAMBA insights are for one calendar month (default = latest month that is not later
         than the month of the Core reporting window).
       * Shares and rank moves are recalculated here from revenue and rank columns, so the
         procedures do not depend on the scale / text format of ShareOfTotalPercent or RankMove.
       * Every HTML builder starts from NVARCHAR(MAX); plain N'' literals are cut at 4,000 chars.
   ===================================================================== */
USE EMR_Data;
GO

/* =====================================================================
   1. PLACEHOLDER: dw.vw_KPI_Interoperability
   The mockup marks interoperability as illustrative, and no table in EMR_Data identifies the
   bank <-> PSP flows yet. This view returns the mockup figures so the KAMBA email works end to end.
   REPLACE THE VIEW BODY with the real logic and set IsPlaceholder = 0 (keep the column names).
   The KAMBA procedure refuses to SEND while IsPlaceholder = 1 (unless @AllowPlaceholder = 1).
   ===================================================================== */
CREATE OR ALTER VIEW dw.vw_KPI_Interoperability
AS
SELECT  m.MonthStart,
        v.FlowOrder,
        v.FlowLabel,
        v.FlowSub,
        v.TransactionCount,
        v.TransactionValue,
        v.PreviousTransactionCount,
        v.PreviousTransactionValue,
        CAST(1 AS BIT) AS IsPlaceholder
FROM   (SELECT TOP (1) DATEFROMPARTS(YEAR(CurrentPeriodEnd), MONTH(CurrentPeriodEnd), 1) AS MonthStart
        FROM dw.vw_Core_PeriodSummary) AS m
CROSS JOIN (VALUES
    (1, N'Banks ' + NCHAR(8594) + N' PSPs', N'CliQ ' + NCHAR(8594) + N' JoMoPay wallets',
        CAST(1420000 AS BIGINT), CAST(96400000 AS DECIMAL(38,4)),
        CAST(1373308 AS BIGINT), CAST(94417238 AS DECIMAL(38,4))),
    (2, N'PSPs ' + NCHAR(8594) + N' Banks', N'JoMoPay wallets ' + NCHAR(8594) + N' CliQ',
        CAST(1180000 AS BIGINT), CAST(78900000 AS DECIMAL(38,4)),
        CAST(1194332 AS BIGINT), CAST(79536290 AS DECIMAL(38,4)))
) AS v (FlowOrder, FlowLabel, FlowSub, TransactionCount, TransactionValue,
        PreviousTransactionCount, PreviousTransactionValue);
GO

/* =====================================================================
   2. SHARED BUILDER: dw.usp_Core_EmailBlocks
   Reads ONLY dw.vw_Core_PeriodSummary and dw.vw_Core_SystemComparison.
   Returns the HTML in three pieces so each team can insert its own insights in between:
       @PageTop    doctype ... header card
       @CoreBody   KPI cards, value and volume by system, data notes
       @PageBottom dashboard button, periods / definitions footer, closing tags
   ===================================================================== */
CREATE OR ALTER PROCEDURE dw.usp_Core_EmailBlocks
    @TeamName     NVARCHAR(60),
    @LogoUrl      NVARCHAR(500)  = NULL,
    @DashboardUrl NVARCHAR(1000) = NULL,
    @PageTop      NVARCHAR(MAX)  OUTPUT,
    @CoreBody     NVARCHAR(MAX)  OUTPUT,
    @PageBottom   NVARCHAR(MAX)  OUTPUT,
    @Subject      NVARCHAR(255)  OUTPUT,
    @CurrentRange NVARCHAR(40)   OUTPUT,
    @CurrentEnd   DATE           = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    /* ---------- 1. Reporting window and totals ---------- */
    DECLARE
        @CurStart DATE, @CurEnd DATE, @PrevStart DATE, @PrevEnd DATE, @Days INT,
        @CurCnt BIGINT, @PrevCnt BIGINT, @CurVal DECIMAL(38,4), @PrevVal DECIMAL(38,4),
        @CovIpsCur INT, @CovIpsPrev INT, @CovEccuCur INT, @CovEccuPrev INT;

    SELECT TOP (1)
        @CurStart     = CurrentPeriodStart,
        @CurEnd       = CurrentPeriodEnd,
        @PrevStart    = PreviousPeriodStart,
        @PrevEnd      = PreviousPeriodEnd,
        @Days         = ExpectedDaysPerPeriod,
        @CurCnt       = CurrentTotalTransactionCount,
        @PrevCnt      = PreviousTotalTransactionCount,
        @CurVal       = CurrentTotalTransactionValue,
        @PrevVal      = PreviousTotalTransactionValue,
        @CovIpsCur    = CurrentIPSDatesWithRows,
        @CovIpsPrev   = PreviousIPSDatesWithRows,
        @CovEccuCur   = CurrentECCUDatesWithRows,
        @CovEccuPrev  = PreviousECCUDatesWithRows
    FROM dw.vw_Core_PeriodSummary;

    IF @CurStart IS NULL OR @CurEnd IS NULL
        THROW 51001, 'dw.vw_Core_PeriodSummary returned no reporting window (no IPS / ECCU data).', 1;

    /* ---------- 2. One display unit for the whole page ---------- */
    DECLARE @BigV FLOAT, @DivF FLOAT, @Sfx NVARCHAR(2);
    SET @BigV = CASE WHEN ABS(COALESCE(@CurVal,0)) >= ABS(COALESCE(@PrevVal,0))
                     THEN ABS(COALESCE(@CurVal,0)) ELSE ABS(COALESCE(@PrevVal,0)) END;
    SELECT @DivF = CASE WHEN @BigV >= 1000000000 THEN 1000000000.0
                        WHEN @BigV >= 1000000    THEN 1000000.0
                        WHEN @BigV >= 1000       THEN 1000.0 ELSE 1.0 END,
           @Sfx  = CASE WHEN @BigV >= 1000000000 THEN N'B'
                        WHEN @BigV >= 1000000    THEN N'M'
                        WHEN @BigV >= 1000       THEN N'K' ELSE N'' END;

    /* ---------- 3. System / SubSystem data ---------- */
    DECLARE @Sub TABLE
    (
        SystemName NVARCHAR(50), SubSystem NVARCHAR(50),
        CurVal DECIMAL(38,4), PrevVal DECIMAL(38,4), CurCnt BIGINT, PrevCnt BIGINT
    );
    INSERT INTO @Sub (SystemName, SubSystem, CurVal, PrevVal, CurCnt, PrevCnt)
    SELECT SystemName,
           COALESCE(SubSystem, SystemName),
           SUM(COALESCE(CurrentTransactionValue, 0)),
           SUM(COALESCE(PreviousTransactionValue, 0)),
           SUM(COALESCE(CurrentTransactionCount, 0)),
           SUM(COALESCE(PreviousTransactionCount, 0))
    FROM dw.vw_Core_SystemComparison
    WHERE SystemName IS NOT NULL
    GROUP BY SystemName, COALESCE(SubSystem, SystemName);

    -- Keep Core KPI totals consistent with the displayed mapped systems.
    SELECT
        @CurVal = COALESCE(SUM(CurVal), 0),
        @PrevVal = COALESCE(SUM(PrevVal), 0),
        @CurCnt = COALESCE(SUM(CurCnt), 0),
        @PrevCnt = COALESCE(SUM(PrevCnt), 0)
    FROM @Sub
    WHERE NOT (SystemName = N'IPS' AND SubSystem = N'Unmapped');

    DECLARE @Sys TABLE
    (
        Ord INT, SystemName NVARCHAR(50), Color NVARCHAR(7),
        CurVal DECIMAL(38,4), PrevVal DECIMAL(38,4), CurCnt BIGINT, PrevCnt BIGINT, Chg DECIMAL(19,4),
        ValText NVARCHAR(40), CntText NVARCHAR(40), ShareText NVARCHAR(20), ShareW NVARCHAR(10),
        CountShareText NVARCHAR(20), CountShareW NVARCHAR(10), TileW NVARCHAR(10),
        PillText NVARCHAR(40), PillFg NVARCHAR(7), PillBg NVARCHAR(7)
    );

    /* IPS is split into mapped CliQ and JoMoPay tiles; unmapped IPS is excluded from Core. */
    INSERT INTO @Sys (Ord, SystemName, CurVal, PrevVal, CurCnt, PrevCnt)
    SELECT
        CASE DisplayName WHEN N'ECCU' THEN 1 WHEN N'CliQ' THEN 2 WHEN N'JoMoPay' THEN 3
                         WHEN N'eFAWATEERcom' THEN 4 WHEN N'ACH' THEN 5 ELSE 9 END,
        DisplayName, SUM(CurVal), SUM(PrevVal), SUM(CurCnt), SUM(PrevCnt)
    FROM
    (
        SELECT CASE WHEN SystemName = N'IPS' THEN SubSystem
                    ELSE SystemName END AS DisplayName,
               CurVal, PrevVal, CurCnt, PrevCnt
        FROM @Sub
        WHERE NOT (SystemName = N'IPS' AND SubSystem = N'Unmapped')
    ) AS d
    GROUP BY DisplayName;

    DECLARE @SysCount INT = (SELECT COUNT(*) FROM @Sys);
    DECLARE @SumCur DECIMAL(38,4) = COALESCE((SELECT SUM(CurVal) FROM @Sys), 0);
    DECLARE @SumCnt DECIMAL(38,4) = COALESCE((SELECT SUM(CAST(CurCnt AS DECIMAL(38,4))) FROM @Sys), 0);
    IF @SysCount = 0
        THROW 51004, 'dw.vw_Core_SystemComparison returned no rows.', 1;

    UPDATE @Sys SET
        Color = CASE SystemName WHEN N'ECCU' THEN N'#FFB600' WHEN N'CliQ' THEN N'#6f7271'
                                WHEN N'JoMoPay' THEN N'#6B7A99' WHEN N'eFAWATEERcom' THEN N'#ae841f'
                                ELSE N'#b9baba' END,
        Chg = 100.0 * (CurVal - PrevVal) / NULLIF(PrevVal, 0),
        ValText = FORMAT(CAST(CurVal AS FLOAT) / @DivF, 'N2', 'en-US') + @Sfx,
        CntText = CASE WHEN CurCnt >= 1000000 THEN FORMAT(CurCnt / 1000000.0, 'N2', 'en-US') + N'M'
                       WHEN CurCnt >= 1000 THEN FORMAT(CurCnt / 1000.0, 'N1', 'en-US') + N'K'
                       ELSE FORMAT(CurCnt, 'N0', 'en-US') END,
        ShareText = CASE WHEN @SumCur > 0 THEN FORMAT(100.0 * CurVal / @SumCur, 'N1', 'en-US') + N'%' ELSE N'n/a' END,
        ShareW = CONVERT(NVARCHAR(10), CONVERT(DECIMAL(7,2), CASE WHEN @SumCur > 0 THEN 100.0 * CurVal / @SumCur ELSE 0 END)),
        CountShareText = CASE WHEN @SumCnt > 0 THEN FORMAT(100.0 * CurCnt / @SumCnt, 'N1', 'en-US') + N'%' ELSE N'n/a' END,
        CountShareW = CONVERT(NVARCHAR(10), CONVERT(DECIMAL(7,2), CASE WHEN @SumCnt > 0 THEN 100.0 * CurCnt / @SumCnt ELSE 0 END)),
        TileW = CONVERT(NVARCHAR(10), CONVERT(DECIMAL(7,2), 100.0 / @SysCount));

    UPDATE @Sys SET
        PillText = CASE WHEN Chg IS NULL THEN N'n/a'
                        WHEN Chg >= 0 THEN N'&#9650; +' + FORMAT(Chg, 'N1', 'en-US') + N'%'
                        ELSE N'&#9660; ' + FORMAT(Chg, 'N1', 'en-US') + N'%' END,
        PillFg = CASE WHEN Chg IS NULL THEN N'#6f7271' WHEN Chg >= 0 THEN N'#15803d' ELSE N'#b91c1c' END,
        PillBg = CASE WHEN Chg IS NULL THEN N'#eceae6' WHEN Chg >= 0 THEN N'#e6f2ea' ELSE N'#f8e6e6' END;

    /* ---------- 5. KPI cards ---------- */
    DECLARE @Kpi TABLE
    (
        Ord INT, Label NVARCHAR(40), Pad NVARCHAR(20), SmallHtml NVARCHAR(200),
        CurVal DECIMAL(38,4), PrevVal DECIMAL(38,4), Mx DECIMAL(38,4), Chg DECIMAL(19,4),
        CurText NVARCHAR(40), PrevText NVARCHAR(40), CurW NVARCHAR(10), PrevW NVARCHAR(10),
        PillText NVARCHAR(40), PillFg NVARCHAR(7), PillBg NVARCHAR(7)
    );
    INSERT INTO @Kpi (Ord, Label, Pad, SmallHtml, CurVal, PrevVal)
    VALUES (1, N'Number of transactions', N'0 6px 0 0', N'',
            COALESCE(@CurCnt, 0), COALESCE(@PrevCnt, 0)),
           (2, N'Value of transactions',  N'0 0 0 6px',
            N'<span style="font-size:13px;line-height:13px;font-weight:normal;color:#6f7271;">&nbsp;JOD</span>',
            COALESCE(@CurVal, 0), COALESCE(@PrevVal, 0));

    UPDATE @Kpi SET
        Mx       = CASE WHEN CurVal >= PrevVal THEN CurVal ELSE PrevVal END,
        Chg      = 100.0 * (CurVal - PrevVal) / NULLIF(PrevVal, 0),
        CurText  = CASE WHEN Ord = 1
                        THEN CASE WHEN CurVal >= 1000000 THEN FORMAT(CAST(CurVal AS FLOAT) / 1000000.0, 'N2', 'en-US') + N'M'
                                  ELSE FORMAT(CurVal, 'N0', 'en-US') END
                        ELSE FORMAT(CAST(CurVal AS FLOAT) / @DivF, 'N2', 'en-US') + @Sfx END,
        PrevText = CASE WHEN Ord = 1
                        THEN CASE WHEN PrevVal >= 1000000 THEN FORMAT(CAST(PrevVal AS FLOAT) / 1000000.0, 'N2', 'en-US') + N'M'
                                  ELSE FORMAT(PrevVal, 'N0', 'en-US') END
                        ELSE FORMAT(CAST(PrevVal AS FLOAT) / @DivF, 'N2', 'en-US') + @Sfx END;

    UPDATE @Kpi SET
        CurW     = CONVERT(NVARCHAR(10), CONVERT(DECIMAL(5,1), CASE WHEN COALESCE(100.0 * CurVal  / NULLIF(Mx, 0), 0) < 1 THEN 1.0 ELSE 100.0 * CurVal  / NULLIF(Mx, 0) END)),
        PrevW    = CONVERT(NVARCHAR(10), CONVERT(DECIMAL(5,1), CASE WHEN COALESCE(100.0 * PrevVal / NULLIF(Mx, 0), 0) < 1 THEN 1.0 ELSE 100.0 * PrevVal / NULLIF(Mx, 0) END)),
        PillText = CASE WHEN Chg IS NULL THEN N'n/a'
                        WHEN Chg >= 0 THEN N'&#9650; +' + FORMAT(Chg, 'N1', 'en-US') + N'%'
                        ELSE N'&#9660; ' + FORMAT(Chg, 'N1', 'en-US') + N'%' END,
        PillFg   = CASE WHEN Chg IS NULL THEN N'#6f7271' WHEN Chg >= 0 THEN N'#15803d' ELSE N'#b91c1c' END,
        PillBg   = CASE WHEN Chg IS NULL THEN N'#eceae6' WHEN Chg >= 0 THEN N'#e6f2ea' ELSE N'#f8e6e6' END;

    /* ---------- 6. Text pieces ---------- */
    DECLARE
        @PrevRange      NVARCHAR(40) = FORMAT(@PrevStart, 'dd MMM yyyy', 'en-US') + N' - ' + FORMAT(@PrevEnd, 'dd MMM yyyy', 'en-US'),
        @DaysText       NVARCHAR(10) = COALESCE(CONVERT(NVARCHAR(10), @Days), N''),
        @TotalValueText NVARCHAR(60) = FORMAT(CAST(@SumCur AS FLOAT) / @DivF, 'N2', 'en-US') + @Sfx + N' JOD',
        @UnitNote       NVARCHAR(40) = CASE WHEN @Sfx = N'' THEN N'Values in JOD' ELSE N'Values in ' + @Sfx + N' JOD' END,
        @Generated      NVARCHAR(20) = CONVERT(NVARCHAR(16), GETDATE(), 120),
        @LogoBlock      NVARCHAR(MAX),
        @TeamLine       NVARCHAR(MAX),
        @SafeUrl        NVARCHAR(MAX),
        @Sp             NVARCHAR(MAX) = N'<tr><td height="16" style="font-size:1px;line-height:16px;mso-line-height-rule:exactly;">&nbsp;</td></tr>' + NCHAR(10);

    SET @CurrentRange = FORMAT(@CurStart, 'dd MMM yyyy', 'en-US') + N' - ' + FORMAT(@CurEnd, 'dd MMM yyyy', 'en-US');
    SET @CurrentEnd   = @CurEnd;

    SET @LogoBlock = CASE WHEN @LogoUrl IS NOT NULL AND LTRIM(RTRIM(@LogoUrl)) <> N''
        THEN N'<img src="' + @LogoUrl + N'" alt="JoPACC" height="52" style="display:block;margin:0;border:0;height:52px;width:auto;max-width:100%;">'
        ELSE N'<div style="font-family:Arial,Helvetica,sans-serif;font-size:20px;font-weight:bold;letter-spacing:1px;color:#727472;"><span style="color:#FDB613;">JO</span>PACC</div>' END;

    SET @TeamLine = CASE WHEN @TeamName IS NULL OR LTRIM(RTRIM(@TeamName)) = N'' THEN N''
        ELSE N'<div style="font-family:Arial,Helvetica,sans-serif;font-size:11px;letter-spacing:2px;color:#9ea1a2;padding-top:6px;text-transform:uppercase;">'
             + @TeamName + N'</div>' END;

    SET @Subject = N'JoPACC Executive Monthly Report | ' + COALESCE(@TeamName + N' | ', N'') + @CurrentRange;

    /* ---------- 7. Data-quality notes (shown only when something is off) ---------- */
    DECLARE @NoteLines NVARCHAR(MAX) = N'', @Notes NVARCHAR(MAX) = N'';

    IF COALESCE(@CovIpsCur, 0) < @Days OR COALESCE(@CovIpsPrev, 0) < @Days
       OR COALESCE(@CovEccuCur, 0) < @Days OR COALESCE(@CovEccuPrev, 0) < @Days
        SET @NoteLines += N'<b>Data coverage:</b> IPS ' + CONVERT(NVARCHAR(10), COALESCE(@CovIpsCur, 0)) + N'/' + @DaysText
            + N' days (current), ' + CONVERT(NVARCHAR(10), COALESCE(@CovIpsPrev, 0)) + N'/' + @DaysText
            + N' (previous) &middot; ECCU ' + CONVERT(NVARCHAR(10), COALESCE(@CovEccuCur, 0)) + N'/' + @DaysText
            + N', ' + CONVERT(NVARCHAR(10), COALESCE(@CovEccuPrev, 0)) + N'/' + @DaysText
            + N'. Changes may be affected by missing days.<br>';

    /* ---------- 8. Build the Core view pieces ---------- */
    DECLARE
        @KpiCells NVARCHAR(MAX), @StackCells NVARCHAR(MAX), @TileCells NVARCHAR(MAX),
        @CountStackCells NVARCHAR(MAX), @CountTileCells NVARCHAR(MAX);

    -- KPI cards (rolling current period vs previous period)
    SELECT @KpiCells =
    (
        SELECT
            CAST(N'' AS NVARCHAR(MAX)) +
            N'<td width="50%" valign="top" style="padding:' + COALESCE(k.Pad, N'') + N';">' +
            N'<table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%" height="100%" bgcolor="#ffffff" style="background-color:#ffffff;border-radius:16px;box-shadow:inset 0 -4px 0 #FDB813,0 4px 18px rgba(20,30,50,.10);height:100%;">' +
            N'<tr><td align="center" style="padding:20px 14px 4px;font-family:Arial,Helvetica,sans-serif;font-size:14px;font-weight:bold;color:#5b6472;">' + COALESCE(k.Label, N'') + N'</td></tr>' +
            N'<tr><td align="center" style="padding:10px 14px;font-family:Arial,Helvetica,sans-serif;font-size:38px;line-height:44px;font-weight:bold;color:#1f2a44;">' + COALESCE(k.CurText, N'') + COALESCE(k.SmallHtml, N'') + N'</td></tr>' +
            N'<tr><td align="center" style="padding:4px 10px 16px;font-family:Arial,Helvetica,sans-serif;"><span style="display:inline-block;font-size:13px;font-weight:bold;color:' + COALESCE(k.PillFg, N'') +
            N';background-color:' + COALESCE(k.PillBg, N'') + N';border-radius:999px;padding:5px 11px;">' + COALESCE(k.PillText, N'') +
            N'</span><span style="font-size:12px;color:#5b6472;"> vs previous ' + COALESCE(@DaysText, N'') + N' days</span></td></tr>' +
            N'<tr><td style="padding:0 16px 18px;"><table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%">' +
            N'<tr><td width="58" style="font-family:Arial,Helvetica,sans-serif;font-size:12px;color:#5b6472;padding:4px 0;">Current</td><td style="padding:4px 8px;"><table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%" bgcolor="#eef0f4"><tr><td width="' + COALESCE(k.CurW, N'') +
            N'%" height="9" bgcolor="#FDB813" style="background-color:#FDB813;border-radius:6px;font-size:1px;line-height:9px;">&nbsp;</td><td></td></tr></table></td><td width="66" align="right" style="font-family:Arial,Helvetica,sans-serif;font-size:12px;font-weight:bold;color:#1f2a44;">' + COALESCE(k.CurText, N'') +
            N'</td></tr><tr><td width="58" style="font-family:Arial,Helvetica,sans-serif;font-size:12px;color:#5b6472;padding:4px 0;">Previous</td><td style="padding:4px 8px;"><table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%" bgcolor="#eef0f4"><tr><td width="' + COALESCE(k.PrevW, N'') +
            N'%" height="9" bgcolor="#8a93a6" style="background-color:#8a93a6;border-radius:6px;font-size:1px;line-height:9px;">&nbsp;</td><td></td></tr></table></td><td width="66" align="right" style="font-family:Arial,Helvetica,sans-serif;font-size:12px;font-weight:bold;color:#1f2a44;">' + COALESCE(k.PrevText, N'') +
            N'</td></tr></table></td></tr></table></td>'
        FROM @Kpi AS k
        ORDER BY k.Ord
        FOR XML PATH(''), TYPE
    ).value('.', 'NVARCHAR(MAX)');

    -- Value-of-transactions stacked bar and system tiles
    SELECT @StackCells =
    (
        SELECT CAST(N'' AS NVARCHAR(MAX)) +
            N'<td width="' + COALESCE(s.ShareW, N'0') + N'%" height="16" bgcolor="' + COALESCE(s.Color, N'#b9baba') +
            N'" style="background-color:' + COALESCE(s.Color, N'#b9baba') + N';border-radius:6px;border-right:3px solid #ffffff;font-size:1px;line-height:16px;">&nbsp;</td>'
        FROM @Sys AS s ORDER BY s.Ord, s.SystemName
        FOR XML PATH(''), TYPE
    ).value('.', 'NVARCHAR(MAX)');

    SELECT @TileCells =
    (
        SELECT CAST(N'' AS NVARCHAR(MAX)) +
            N'<td width="' + COALESCE(s.TileW, N'') + N'%" valign="top" style="padding:0 4px;">' +
            N'<table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%" bgcolor="#f4f5f8" style="background-color:#f4f5f8;border-radius:12px;"><tr><td align="center" style="padding:14px 6px;font-family:Arial,Helvetica,sans-serif;">' +
            N'<div style="font-size:12px;color:#5b6472;"><span style="color:' + COALESCE(s.Color, N'') + N';">&#9632;</span> ' + COALESCE(s.SystemName, N'') + N'</div>' +
            N'<div style="font-size:22px;line-height:26px;font-weight:bold;color:#1f2a44;padding-top:8px;">' + COALESCE(s.ValText, N'') + N'</div>' +
            N'<div style="font-size:12px;color:#5b6472;padding-top:2px;">' + COALESCE(s.ShareText, N'n/a') + N' of total</div>' +
            N'<div style="font-size:11px;color:#5b6472;padding-top:5px;">' + COALESCE(s.CntText, N'0') + N' transactions</div>' +
            N'<div style="font-size:11px;font-weight:bold;color:' + COALESCE(s.PillFg, N'#5b6472') + N';padding-top:7px;">' + COALESCE(s.PillText, N'n/a') + N'</div>' +
            N'<div style="font-size:10px;color:#5b6472;padding-top:3px;">vs previous period</div>' +
            N'</td></tr></table></td>'
        FROM @Sys AS s ORDER BY s.Ord, s.SystemName
        FOR XML PATH(''), TYPE
    ).value('.', 'NVARCHAR(MAX)');

    -- Volume-of-transactions stacked bar and system tiles
    SELECT @CountStackCells =
    (
        SELECT CAST(N'' AS NVARCHAR(MAX)) +
            N'<td width="' + COALESCE(s.CountShareW, N'0') + N'%" height="16" bgcolor="' + COALESCE(s.Color, N'#b9baba') +
            N'" style="background-color:' + COALESCE(s.Color, N'#b9baba') + N';border-radius:6px;border-right:3px solid #ffffff;font-size:1px;line-height:16px;">&nbsp;</td>'
        FROM @Sys AS s ORDER BY s.Ord, s.SystemName
        FOR XML PATH(''), TYPE
    ).value('.', 'NVARCHAR(MAX)');

    SELECT @CountTileCells =
    (
        SELECT CAST(N'' AS NVARCHAR(MAX)) +
            N'<td width="' + COALESCE(s.TileW, N'') + N'%" valign="top" style="padding:0 4px;">' +
            N'<table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%" bgcolor="#f4f5f8" style="background-color:#f4f5f8;border-radius:12px;"><tr><td align="center" style="padding:14px 6px;font-family:Arial,Helvetica,sans-serif;">' +
            N'<div style="font-size:12px;color:#5b6472;"><span style="color:' + COALESCE(s.Color, N'') + N';">&#9632;</span> ' + COALESCE(s.SystemName, N'') + N'</div>' +
            N'<div style="font-size:22px;line-height:26px;font-weight:bold;color:#1f2a44;padding-top:8px;">' + COALESCE(s.CntText, N'0') + N'</div>' +
            N'<div style="font-size:12px;color:#5b6472;padding-top:2px;">' + COALESCE(s.CountShareText, N'n/a') + N' of total</div>' +
            N'<div style="font-size:11px;font-weight:bold;color:' +
                CASE WHEN s.PrevCnt IS NULL OR s.PrevCnt = 0 THEN N'#5b6472'
                     WHEN s.CurCnt >= s.PrevCnt THEN N'#17803d' ELSE N'#b42318' END + N';padding-top:7px;">' +
                CASE WHEN s.PrevCnt IS NULL OR s.PrevCnt = 0 THEN N'n/a'
                     WHEN s.CurCnt >= s.PrevCnt THEN N'&#9650; +' + FORMAT(100.0 * (s.CurCnt - s.PrevCnt) / NULLIF(s.PrevCnt,0), 'N1', 'en-US') + N'%'
                     ELSE N'&#9660; ' + FORMAT(100.0 * (s.CurCnt - s.PrevCnt) / NULLIF(s.PrevCnt,0), 'N1', 'en-US') + N'%' END + N'</div>' +
            N'<div style="font-size:10px;color:#5b6472;padding-top:3px;">vs previous period</div>' +
            N'</td></tr></table></td>'
        FROM @Sys AS s ORDER BY s.Ord, s.SystemName
        FOR XML PATH(''), TYPE
    ).value('.', 'NVARCHAR(MAX)');

    IF @NoteLines <> N''
        SET @Notes =
            CAST(N'' AS NVARCHAR(MAX)) +
            N'<tr><td><table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%" bgcolor="#fff7e0" style="background-color:#fff7e0;border:1px solid #FFB600;border-radius:10px;"><tr><td style="padding:10px 14px;font-family:Arial,Helvetica,sans-serif;font-size:12px;line-height:18px;color:#6f5300;">' +
            COALESCE(@NoteLines, N'') + N'</td></tr></table></td></tr>' + NCHAR(10) + @Sp;

    /* ---------- 9. PAGE TOP: doctype, header card ---------- */
    SET @PageTop =
        CAST(N'' AS NVARCHAR(MAX)) +
        N'<!DOCTYPE html>' + NCHAR(10) +
        N'<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><meta name="color-scheme" content="light only"><meta name="supported-color-schemes" content="light only"><title>JoPACC Executive Monthly Report</title>' +
        N'<style>@media print{body{-webkit-print-color-adjust:exact;print-color-adjust:exact;}}</style></head>' + NCHAR(10) +
        N'<body style="margin:0;padding:0;background-color:#f4f4f2;">' + NCHAR(10) +
        N'<table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%" bgcolor="#f4f4f2" style="background-color:#f4f4f2;"><tr><td align="center" style="padding:24px 12px;">' + NCHAR(10) +
        N'<table role="presentation" cellpadding="0" cellspacing="0" border="0" width="640" style="width:640px;max-width:100%;font-family:Arial,Helvetica,sans-serif;color:#2b2e2d;">' + NCHAR(10) +
        N'<tr><td bgcolor="#ffffff" style="background-color:#ffffff;border-radius:16px;border-bottom:4px solid #FDB813;padding:18px 20px;font-family:Arial,Helvetica,sans-serif;box-shadow:0 4px 18px rgba(20,30,50,.10);">' + NCHAR(10) +
        N'<table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%"><tr>' +
        N'<td width="25%" align="left" valign="middle" style="padding-right:8px;">' + @LogoBlock + N'</td>' +
        N'<td width="50%" align="center" valign="middle">' +
        N'<div style="font-family:Arial,Helvetica,sans-serif;font-size:25px;line-height:30px;font-weight:bold;color:#1f2a44;">Executive <span style="color:#FDB813;">MONTHLY</span> Report</div>' +
        N'<div style="font-family:Arial,Helvetica,sans-serif;font-size:16px;font-weight:bold;color:#1f2a44;padding-top:7px;">&mdash; &nbsp; All Systems Summary &nbsp; &mdash;</div>' +
        N'<div style="font-family:Arial,Helvetica,sans-serif;font-size:13px;color:#7a8394;padding-top:5px;">' + FORMAT(@CurEnd, 'MMM yyyy', 'en-US') + N' &middot; ' + @CurrentRange + N'</div>' +
        N'</td><td width="25%">&nbsp;</td>' +
        N'</tr></table>' + @TeamLine + NCHAR(10) +
        N'</td></tr>' + NCHAR(10) + @Sp;

    /* ---------- 10. CORE BODY: match Summary_system_v2 ---------- */
    SET @CoreBody =
        CAST(N'' AS NVARCHAR(MAX)) +
        N'<tr><td><table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%"><tr>' +
        COALESCE(@KpiCells, N'') +
        N'</tr></table></td></tr>' + NCHAR(10) + @Sp +

        /* Value per system */
        N'<tr><td bgcolor="#ffffff" style="background-color:#ffffff;border-radius:16px;padding:22px 18px 20px;font-family:Arial,Helvetica,sans-serif;box-shadow:0 4px 18px rgba(20,30,50,.10);">' +
        N'<div align="center" style="font-family:Arial,Helvetica,sans-serif;font-size:18px;font-weight:bold;color:#1f2a44;padding-bottom:5px;">Value of transactions per system</div>' +
        N'<div align="center" style="font-family:Arial,Helvetica,sans-serif;font-size:12px;color:#5b6472;padding-bottom:16px;">' + @TotalValueText + N' total</div>' +
        N'<table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%"><tr>' + COALESCE(@StackCells, N'') + N'</tr></table>' +
        N'<table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%"><tr><td height="18" style="font-size:1px;line-height:18px;">&nbsp;</td></tr></table>' +
        N'<table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%"><tr>' + COALESCE(@TileCells, N'') + N'</tr></table>' +
        N'</td></tr>' + NCHAR(10) + @Sp +

        /* Volume per system */
        N'<tr><td bgcolor="#ffffff" style="background-color:#ffffff;border-radius:16px;padding:22px 18px 20px;font-family:Arial,Helvetica,sans-serif;box-shadow:0 4px 18px rgba(20,30,50,.10);">' +
        N'<div align="center" style="font-family:Arial,Helvetica,sans-serif;font-size:18px;font-weight:bold;color:#1f2a44;padding-bottom:5px;">Volume of transactions per system</div>' +
        N'<div align="center" style="font-family:Arial,Helvetica,sans-serif;font-size:12px;color:#5b6472;padding-bottom:16px;">' +
            CASE WHEN COALESCE(@CurCnt,0) >= 1000000 THEN FORMAT(@CurCnt / 1000000.0, 'N2', 'en-US') + N'M'
                 WHEN COALESCE(@CurCnt,0) >= 1000 THEN FORMAT(@CurCnt / 1000.0, 'N1', 'en-US') + N'K'
                 ELSE FORMAT(COALESCE(@CurCnt,0), 'N0', 'en-US') END + N' transactions total</div>' +
        N'<table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%"><tr>' + COALESCE(@CountStackCells, N'') + N'</tr></table>' +
        N'<table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%"><tr><td height="18" style="font-size:1px;line-height:18px;">&nbsp;</td></tr></table>' +
        N'<table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%"><tr>' + COALESCE(@CountTileCells, N'') + N'</tr></table>' +
        N'</td></tr>' + NCHAR(10) + @Sp +
        @Notes;

    /* ---------- 11. PAGE BOTTOM: dashboard button, periods footer, closing ---------- */
    SET @SafeUrl = REPLACE(COALESCE(LTRIM(RTRIM(@DashboardUrl)), N''), N'&', N'&amp;');
    SET @SafeUrl = REPLACE(@SafeUrl, N'"', N'&quot;');

    SET @PageBottom = CAST(N'' AS NVARCHAR(MAX));

    IF @SafeUrl <> N''
        SET @PageBottom +=
            N'<tr><td align="center" bgcolor="#ffffff" style="background-color:#ffffff;border-radius:14px;border-bottom:4px solid #FFB600;padding:22px 20px;font-family:Arial,Helvetica,sans-serif;">' + NCHAR(10) +
            N'<div style="font-family:Arial,Helvetica,sans-serif;font-size:16px;font-weight:bold;color:#2b2e2d;">Explore the full dashboard</div>' + NCHAR(10) +
            N'<div style="font-family:Arial,Helvetica,sans-serif;font-size:13px;line-height:19px;color:#6f7271;padding:6px 0 16px;">Open the interactive Power BI dashboard for detailed, filterable insights beyond this summary.</div>' + NCHAR(10) +
            N'<table role="presentation" cellpadding="0" cellspacing="0" border="0" align="center"><tr><td align="center" bgcolor="#FFB600" style="background-color:#FFB600;border-radius:10px;">' +
            N'<a href="' + @SafeUrl + N'" target="_blank" style="display:inline-block;padding:12px 28px;font-family:Arial,Helvetica,sans-serif;font-size:14px;font-weight:bold;color:#2b2e2d;text-decoration:none;">Open dashboard in Power BI &rarr;</a>' +
            N'</td></tr></table>' + NCHAR(10) +
            N'</td></tr>' + NCHAR(10) + @Sp;

    SET @PageBottom +=
        N'<tr><td><table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%" bgcolor="#ffffff" style="background-color:#ffffff;border-radius:14px;"><tr><td style="padding:14px 18px;font-family:Arial,Helvetica,sans-serif;font-size:11px;line-height:17px;color:#6f7271;">' + NCHAR(10) +
        N'<b style="color:#2b2e2d;">Core view - current period:</b> ' + @CurrentRange + N' (' + @DaysText + N' days)<br>' + NCHAR(10) +
        N'<b style="color:#2b2e2d;">Core view - previous period:</b> ' + @PrevRange + N' (' + @DaysText + N' days)<br>' + NCHAR(10) +
        N'CliQ = Bank participants &middot; JoMoPay = mPSP participants &middot; ECCU = all cheques, successful and failed. Values in JOD.<br>' + NCHAR(10) +
        N'<b style="color:#2b2e2d;">Keep a copy:</b> save this email as HTML from your mail client, or print it and choose Save as PDF.' + NCHAR(10) +
        N'</td></tr></table></td></tr>' + NCHAR(10) +
        N'<tr><td align="center" style="padding:14px 0 0;font-family:Arial,Helvetica,sans-serif;font-size:10px;color:#9ea1a2;">JoPACC &middot; Executive Monthly Report &middot; generated ' + @Generated + N'</td></tr>' + NCHAR(10) +
        N'</table></td></tr></table></body></html>' + NCHAR(10);
END;
GO

/* =====================================================================
   3. FINANCE EMAIL: Core view + Total revenue KPI + Revenue by bank + Revenue by PSP
   Reads dw.vw_Fin_TotalRevenue, dw.vw_Fin_BankRevenue, dw.vw_Fin_PSPRevenue
   @FinanceMonth: any date inside the wanted month; NULL = latest month in vw_Fin_TotalRevenue that
   is not later than the month of the Core reporting window (future-dated rows are ignored)
   ===================================================================== */
CREATE OR ALTER PROCEDURE dw.usp_Finance_SummaryEmail
    @Recipients      NVARCHAR(MAX)  = NULL,
    @Send            BIT            = 0,
    @ProfileName     SYSNAME        = NULL,
    @LogoUrl         NVARCHAR(500)  = NULL,
    @DashboardUrl    NVARCHAR(1000) = NULL,
    @AttachmentPaths NVARCHAR(MAX)  = NULL,
    @FinanceMonth    DATE           = NULL
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @PageTop NVARCHAR(MAX), @CoreBody NVARCHAR(MAX), @PageBottom NVARCHAR(MAX),
            @Subject NVARCHAR(255), @CurrentRange NVARCHAR(40), @CurrentEnd DATE;

    EXEC dw.usp_Core_EmailBlocks
         @TeamName = N'Finance', @LogoUrl = @LogoUrl, @DashboardUrl = @DashboardUrl,
         @PageTop = @PageTop OUTPUT, @CoreBody = @CoreBody OUTPUT, @PageBottom = @PageBottom OUTPUT,
         @Subject = @Subject OUTPUT, @CurrentRange = @CurrentRange OUTPUT, @CurrentEnd = @CurrentEnd OUTPUT;

    /* ---------- Finance month and revenue KPI ---------- */
    DECLARE @Month DATE;
    SET @Month = COALESCE(DATEFROMPARTS(YEAR(@FinanceMonth), MONTH(@FinanceMonth), 1),
                          (SELECT MAX(MonthStart) FROM dw.vw_Fin_TotalRevenue
                           WHERE MonthStart <= DATEFROMPARTS(YEAR(@CurrentEnd), MONTH(@CurrentEnd), 1)));

    DECLARE @Total DECIMAL(38,4), @Prev DECIMAL(38,4), @CliqRev DECIMAL(38,4), @EccuRev DECIMAL(38,4);
    SELECT TOP (1) @Total   = COALESCE(TotalRevenue, 0),
                   @Prev    = PreviousMonthRevenue,
                   @CliqRev = COALESCE(CliqRevenue, 0),
                   @EccuRev = COALESCE(ECCURevenue, 0)
    FROM dw.vw_Fin_TotalRevenue
    WHERE MonthStart = @Month;

    IF @Total IS NULL
        THROW 51101, 'dw.vw_Fin_TotalRevenue has no row for the requested month.', 1;

    DECLARE
        @MonthLabel NVARCHAR(30) = FORMAT(@Month, 'MMMM yyyy', 'en-US'),
        @PrevLabel  NVARCHAR(30) = FORMAT(DATEADD(MONTH, -1, @Month), 'MMMM yyyy', 'en-US'),
        @PrevShort  NVARCHAR(10) = FORMAT(DATEADD(MONTH, -1, @Month), 'MMM', 'en-US'),
        @Mom        DECIMAL(19,4) = 100.0 * (@Total - @Prev) / NULLIF(@Prev, 0),
        @Net        DECIMAL(38,4) = @Total - @Prev,
        @MomText    NVARCHAR(40), @MomColor NVARCHAR(7),
        @NetText    NVARCHAR(40), @NetColor NVARCHAR(7),
        @Sp         NVARCHAR(MAX) = N'<tr><td height="16" style="font-size:1px;line-height:16px;mso-line-height-rule:exactly;">&nbsp;</td></tr>' + NCHAR(10);

    SET @MomText  = CASE WHEN @Mom IS NULL THEN N'n/a'
                         WHEN @Mom >= 0 THEN N'&#9650; +' + FORMAT(@Mom, 'N2', 'en-US') + N'%'
                         ELSE N'&#9660; ' + FORMAT(@Mom, 'N2', 'en-US') + N'%' END;
    SET @MomColor = CASE WHEN @Mom IS NULL THEN N'#5b6472' WHEN @Mom >= 0 THEN N'#17803d' ELSE N'#b42318' END;
    SET @NetText  = CASE WHEN @Net IS NULL THEN N'n/a'
                         WHEN ROUND(@Net, 0) > 0 THEN N'+' + FORMAT(ROUND(@Net, 0), 'N0', 'en-US') + N' JOD'
                         ELSE FORMAT(ROUND(@Net, 0), 'N0', 'en-US') + N' JOD' END;
    SET @NetColor = CASE WHEN @Net IS NULL OR ROUND(@Net, 0) = 0 THEN N'#5b6472' WHEN @Net > 0 THEN N'#17803d' ELSE N'#b42318' END;

    /* ---------- Revenue by bank ---------- */
    DECLARE @Bank TABLE
    (
        Ord BIGINT, Name NVARCHAR(400), Rev DECIMAL(38,4), Eccu DECIMAL(38,4), Cliq DECIMAL(38,4),
        Vs DECIMAL(38,4), Mv BIGINT, HasPrev BIT
    );
    INSERT INTO @Bank (Ord, Name, Rev, Eccu, Cliq, Vs, Mv, HasPrev)
    SELECT COALESCE(CurrentRank, ROW_NUMBER() OVER (ORDER BY RevenueJOD DESC, BankName)),
           REPLACE(REPLACE(REPLACE(BankName, N'&', N'&amp;'), N'<', N'&lt;'), N'>', N'&gt;'),
           COALESCE(RevenueJOD, 0), COALESCE(ECCU, 0), COALESCE(CliQ, 0),
           VsPreviousMonthJOD,
           PreviousRank - CurrentRank,
           CASE WHEN PreviousRank IS NULL THEN 0 ELSE 1 END
    FROM dw.vw_Fin_BankRevenue
    WHERE MonthStart = @Month;

    /* ---------- Revenue by PSP (CliQ revenue only) ---------- */
    DECLARE @Psp TABLE
    (
        Ord BIGINT, Name NVARCHAR(400), Rev DECIMAL(38,4), Vs DECIMAL(38,4), Mv BIGINT, HasPrev BIT
    );
    INSERT INTO @Psp (Ord, Name, Rev, Vs, Mv, HasPrev)
    SELECT COALESCE(CurrentRank, ROW_NUMBER() OVER (ORDER BY RevenueJOD DESC, PSPName)),
           REPLACE(REPLACE(REPLACE(PSPName, N'&', N'&amp;'), N'<', N'&lt;'), N'>', N'&gt;'),
           COALESCE(RevenueJOD, 0),
           VsPreviousMonthJOD,
           PreviousRank - CurrentRank,
           CASE WHEN PreviousRank IS NULL THEN 0 ELSE 1 END
    FROM dw.vw_Fin_PSPRevenue
    WHERE MonthStart = @Month;

    DECLARE
        @BankN INT = (SELECT COUNT(*) FROM @Bank),
        @PspN  INT = (SELECT COUNT(*) FROM @Psp),
        @BankRows NVARCHAR(MAX), @PspRows NVARCHAR(MAX),
        @BankTotRev DECIMAL(38,4) = COALESCE((SELECT SUM(Rev)  FROM @Bank), 0),
        @BankTotEcc DECIMAL(38,4) = COALESCE((SELECT SUM(Eccu) FROM @Bank), 0),
        @BankTotCliq DECIMAL(38,4) = COALESCE((SELECT SUM(Cliq) FROM @Bank), 0),
        @BankTotVs  DECIMAL(38,4) = COALESCE((SELECT SUM(Vs)   FROM @Bank), 0),
        @PspTotRev  DECIMAL(38,4) = COALESCE((SELECT SUM(Rev)  FROM @Psp), 0),
        @PspTotVs   DECIMAL(38,4) = COALESCE((SELECT SUM(Vs)   FROM @Psp), 0),
        @TdL NVARCHAR(400) = N'padding:6px;border-bottom:1px solid #eef0f4;font-family:Arial,Helvetica,sans-serif;font-size:12px;color:#1d2433;',
        @TdR NVARCHAR(400),
        @TdC NVARCHAR(400),
        @Th  NVARCHAR(400) = N'padding:8px 6px;background-color:#f4f5f8;font-family:Arial,Helvetica,sans-serif;font-size:11px;color:#5b6472;font-weight:normal;';
    SET @TdR = @TdL + N'text-align:right;white-space:nowrap;';
    SET @TdC = @TdL + N'text-align:center;white-space:nowrap;';

    /* Bank rows */
    SELECT @BankRows = STRING_AGG(CONVERT(NVARCHAR(MAX),
        N'<tr><td style="' + @TdL + N'">' + CONVERT(NVARCHAR(20), Ord) + N'</td>' +
        N'<td style="' + @TdL + N'">' + Name + N'</td>' +
        N'<td style="' + @TdR + N'">' + FORMAT(Rev,  'N0', 'en-US') + N'</td>' +
        N'<td style="' + @TdR + N'">' + FORMAT(Eccu, 'N0', 'en-US') + N'</td>' +
        N'<td style="' + @TdR + N'">' + FORMAT(Cliq, 'N0', 'en-US') + N'</td>' +
        N'<td style="' + @TdR + N'">' + CASE WHEN @Total > 0 THEN FORMAT(100.0 * Rev / @Total, 'N1', 'en-US') + N'%' ELSE N'n/a' END + N'</td>' +
        N'<td style="' + @TdR + N'color:' + CASE WHEN Vs IS NULL OR ROUND(Vs, 0) = 0 THEN N'#5b6472' WHEN Vs > 0 THEN N'#17803d' ELSE N'#b42318' END + N';">' +
            CASE WHEN Vs IS NULL THEN N'&ndash;' WHEN ROUND(Vs, 0) > 0 THEN N'+' + FORMAT(ROUND(Vs, 0), 'N0', 'en-US') ELSE FORMAT(ROUND(Vs, 0), 'N0', 'en-US') END + N'</td>' +
        N'</tr>'),
        N'') WITHIN GROUP (ORDER BY Ord, Name)
    FROM @Bank;

    /* PSP rows */
    SELECT @PspRows = STRING_AGG(CONVERT(NVARCHAR(MAX),
        N'<tr><td style="' + @TdL + N'">' + CONVERT(NVARCHAR(20), Ord) + N'</td>' +
        N'<td style="' + @TdL + N'">' + Name + N'</td>' +
        N'<td style="' + @TdR + N'">' + FORMAT(Rev, 'N0', 'en-US') + N'</td>' +
        N'<td style="' + @TdR + N'">' + CASE WHEN @Total > 0 THEN FORMAT(100.0 * Rev / @Total, 'N1', 'en-US') + N'%' ELSE N'n/a' END + N'</td>' +
        N'<td style="' + @TdR + N'color:' + CASE WHEN Vs IS NULL OR ROUND(Vs, 0) = 0 THEN N'#5b6472' WHEN Vs > 0 THEN N'#17803d' ELSE N'#b42318' END + N';">' +
            CASE WHEN Vs IS NULL THEN N'&ndash;' WHEN ROUND(Vs, 0) > 0 THEN N'+' + FORMAT(ROUND(Vs, 0), 'N0', 'en-US') ELSE FORMAT(ROUND(Vs, 0), 'N0', 'en-US') END + N'</td>' +
        N'</tr>'),
        N'') WITHIN GROUP (ORDER BY Ord, Name)
    FROM @Psp;

    /* ---------- Assemble the Finance insights ---------- */
    DECLARE @Insights NVARCHAR(MAX), @BankCard NVARCHAR(MAX), @PspCard NVARCHAR(MAX);

    SET @BankCard =
        CAST(N'' AS NVARCHAR(MAX)) +
        N'<tr><td bgcolor="#ffffff" style="background-color:#ffffff;border:1px solid #e3e6ec;border-radius:14px;padding:20px 16px 14px;font-family:Arial,Helvetica,sans-serif;">' + NCHAR(10) +
        N'<div style="font-family:Arial,Helvetica,sans-serif;font-size:18px;font-weight:bold;color:#1d2433;">Revenue by bank</div>' + NCHAR(10) +
        N'<div style="font-family:Arial,Helvetica,sans-serif;font-size:12px;color:#5b6472;padding:4px 0 12px;">' + CONVERT(NVARCHAR(10), @BankN) + N' banks &middot; revenue in JOD &middot; change vs ' + @PrevLabel + N'</div>' + NCHAR(10) +
        CASE WHEN @BankN = 0
             THEN N'<div style="font-family:Arial,Helvetica,sans-serif;font-size:13px;color:#5b6472;padding:8px 0;">No bank revenue rows for ' + @MonthLabel + N'.</div>'
             ELSE
        N'<table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%" style="border-collapse:collapse;">' + NCHAR(10) +
        N'<tr><th align="left" style="' + @Th + N'">#</th><th align="left" style="' + @Th + N'">Bank</th>' +
        N'<th align="right" style="' + @Th + N'">Revenue</th><th align="right" style="' + @Th + N'">ECCU</th><th align="right" style="' + @Th + N'">CliQ</th>' +
        N'<th align="right" style="' + @Th + N'">Share</th><th align="right" style="' + @Th + N'">vs ' + @PrevShort + N'</th></tr>' + NCHAR(10) +
        COALESCE(@BankRows, N'') + NCHAR(10) +
        N'<tr><td style="' + @TdL + N'background-color:#f4f5f8;">&nbsp;</td><td style="' + @TdL + N'background-color:#f4f5f8;"><b>Total banks</b></td>' +
        N'<td style="' + @TdR + N'background-color:#f4f5f8;"><b>' + FORMAT(@BankTotRev, 'N0', 'en-US') + N'</b></td>' +
        N'<td style="' + @TdR + N'background-color:#f4f5f8;"><b>' + FORMAT(@BankTotEcc, 'N0', 'en-US') + N'</b></td>' +
        N'<td style="' + @TdR + N'background-color:#f4f5f8;"><b>' + FORMAT(@BankTotCliq, 'N0', 'en-US') + N'</b></td>' +
        N'<td style="' + @TdR + N'background-color:#f4f5f8;"><b>' + CASE WHEN @Total > 0 THEN FORMAT(100.0 * @BankTotRev / @Total, 'N1', 'en-US') + N'%' ELSE N'n/a' END + N'</b></td>' +
        N'<td style="' + @TdR + N'background-color:#f4f5f8;color:' + CASE WHEN ROUND(@BankTotVs, 0) = 0 THEN N'#5b6472' WHEN @BankTotVs > 0 THEN N'#17803d' ELSE N'#b42318' END + N';"><b>' +
            CASE WHEN ROUND(@BankTotVs, 0) > 0 THEN N'+' + FORMAT(ROUND(@BankTotVs, 0), 'N0', 'en-US') ELSE FORMAT(ROUND(@BankTotVs, 0), 'N0', 'en-US') END + N'</b></td></tr>' + NCHAR(10) +
        N'</table>' END + NCHAR(10) +
        N'</td></tr>' + NCHAR(10);

    SET @PspCard =
        CAST(N'' AS NVARCHAR(MAX)) +
        N'<tr><td bgcolor="#ffffff" style="background-color:#ffffff;border:1px solid #e3e6ec;border-radius:14px;padding:20px 16px 14px;font-family:Arial,Helvetica,sans-serif;">' + NCHAR(10) +
        N'<div style="font-family:Arial,Helvetica,sans-serif;font-size:18px;font-weight:bold;color:#1d2433;">Revenue by PSP</div>' + NCHAR(10) +
        N'<div style="font-family:Arial,Helvetica,sans-serif;font-size:12px;color:#5b6472;padding:4px 0 12px;">' + CONVERT(NVARCHAR(10), @PspN) + N' mPSPs &middot; revenue in JOD &middot; change vs ' + @PrevLabel + N'</div>' + NCHAR(10) +
        N'<table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%" style="border-collapse:collapse;">' + NCHAR(10) +
        N'<tr><th align="left" style="' + @Th + N'">#</th><th align="left" style="' + @Th + N'">PSP</th>' +
        N'<th align="right" style="' + @Th + N'">Revenue</th>' +
        N'<th align="right" style="' + @Th + N'">Share</th><th align="right" style="' + @Th + N'">vs ' + @PrevShort + N'</th></tr>' + NCHAR(10) +
        CASE WHEN @PspN = 0
             THEN N'<tr><td colspan="5" style="' + @TdL + N'color:#5b6472;">No PSP revenue rows for ' + @MonthLabel + N'.</td></tr>'
             ELSE COALESCE(@PspRows, N'') END + NCHAR(10) +
        N'<tr><td style="' + @TdL + N'background-color:#f4f5f8;">&nbsp;</td><td style="' + @TdL + N'background-color:#f4f5f8;"><b>Total PSPs</b></td>' +
        N'<td style="' + @TdR + N'background-color:#f4f5f8;"><b>' + FORMAT(@PspTotRev, 'N0', 'en-US') + N'</b></td>' +
        N'<td style="' + @TdR + N'background-color:#f4f5f8;"><b>' + CASE WHEN @Total > 0 THEN FORMAT(100.0 * @PspTotRev / @Total, 'N1', 'en-US') + N'%' ELSE N'n/a' END + N'</b></td>' +
        N'<td style="' + @TdR + N'background-color:#f4f5f8;color:' + CASE WHEN ROUND(@PspTotVs, 0) = 0 THEN N'#5b6472' WHEN @PspTotVs > 0 THEN N'#17803d' ELSE N'#b42318' END + N';"><b>' +
            CASE WHEN ROUND(@PspTotVs, 0) > 0 THEN N'+' + FORMAT(ROUND(@PspTotVs, 0), 'N0', 'en-US') ELSE FORMAT(ROUND(@PspTotVs, 0), 'N0', 'en-US') END + N'</b></td></tr>' + NCHAR(10) +
        N'</table>' + NCHAR(10) +
        N'</td></tr>' + NCHAR(10);

    SET @Insights =
        CAST(N'' AS NVARCHAR(MAX)) +
        /* section header */
        N'<tr><td style="border-bottom:3px solid #FDB813;padding:4px 2px 10px;font-family:Arial,Helvetica,sans-serif;">' +
        N'<div style="font-family:Arial,Helvetica,sans-serif;font-size:22px;font-weight:bold;color:#1d2433;">Finance <span style="color:#FDB813;">insights</span></div>' +
        N'<div style="font-family:Arial,Helvetica,sans-serif;font-size:13px;color:#5b6472;padding-top:2px;">Monthly performance &ndash; ' + @MonthLabel + N'</div>' +
        N'</td></tr>' + NCHAR(10) + @Sp +
        /* total revenue KPI */
        N'<tr><td bgcolor="#ffffff" style="background-color:#ffffff;border:1px solid #e3e6ec;border-left:6px solid #FDB813;border-radius:14px;padding:18px 20px;font-family:Arial,Helvetica,sans-serif;">' + NCHAR(10) +
        N'<table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%"><tr>' + NCHAR(10) +
        N'<td valign="middle" align="center" width="52%" style="font-family:Arial,Helvetica,sans-serif;text-align:center;">' +
        N'<div style="font-size:14px;color:#5b6472;">Total revenue</div>' +
        N'<div style="font-size:34px;line-height:40px;font-weight:bold;color:#1d2433;padding-top:4px;">' + FORMAT(ROUND(@Total, 0), 'N0', 'en-US') + N' <span style="font-size:16px;font-weight:normal;color:#5b6472;">JOD</span></div>' +
        N'<div style="font-size:12px;color:#5b6472;padding-top:4px;">ECCU ' + FORMAT(ROUND(@EccuRev, 0), 'N0', 'en-US') + N' + CliQ ' + FORMAT(ROUND(@CliqRev, 0), 'N0', 'en-US') + N'</div>' +
        N'</td>' + NCHAR(10) +
        N'<td width="1" bgcolor="#d8dce4" style="background-color:#d8dce4;font-size:1px;line-height:1px;">&nbsp;</td>' + NCHAR(10) +
        N'<td valign="middle" style="padding-left:16px;font-family:Arial,Helvetica,sans-serif;">' +
        N'<table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%" bgcolor="#f4f5f8" style="background-color:#f4f5f8;border-radius:10px;"><tr><td style="padding:10px 14px;font-family:Arial,Helvetica,sans-serif;">' +
        N'<div style="font-size:12px;color:#5b6472;">Month over month</div>' +
        N'<div style="font-size:20px;font-weight:bold;color:' + @MomColor + N';">' + @MomText + N'</div>' +
        N'<div style="font-size:12px;color:#5b6472;">vs ' + @PrevLabel + N'</div></td></tr></table>' +
        N'<table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%"><tr><td height="8" style="font-size:1px;line-height:8px;">&nbsp;</td></tr></table>' +
        N'<table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%" bgcolor="#f4f5f8" style="background-color:#f4f5f8;border-radius:10px;"><tr><td style="padding:10px 14px;font-family:Arial,Helvetica,sans-serif;">' +
        N'<div style="font-size:12px;color:#5b6472;">Net change</div>' +
        N'<div style="font-size:20px;font-weight:bold;color:' + @NetColor + N';">' + @NetText + N'</div>' +
        N'<div style="font-size:12px;color:#5b6472;">vs ' + @PrevLabel + N'</div></td></tr></table>' +
        N'</td>' + NCHAR(10) +
        N'</tr></table>' + NCHAR(10) +
        N'</td></tr>' + NCHAR(10) + @Sp +
        @BankCard + @Sp +
        @PspCard + @Sp +
        N'<tr><td style="padding:0 4px 4px;font-family:Arial,Helvetica,sans-serif;font-size:11px;line-height:17px;color:#6f7271;">Finance figures cover the calendar month shown; the Core view above uses the rolling reporting window. Shares are of total revenue (banks + PSPs).</td></tr>' + NCHAR(10) + @Sp;

    DECLARE @Html NVARCHAR(MAX) = @PageTop + @CoreBody + @Insights + @PageBottom;
    SET @Subject = REPLACE(@Subject, N'| Finance |', N'| Finance | ' + @MonthLabel + N' |');

    /* ---------- Preview or send ---------- */
    IF @Send = 0
    BEGIN
        SELECT @Subject AS EmailSubject, @CurrentRange AS CoreWindow, @MonthLabel AS FinanceMonth,
               @Total - (@BankTotRev + @PspTotRev) AS Diff_TotalVsBanksPlusPSPs,   -- should be 0
               @Html AS EmailHTML;                                                  -- copy the cell, save as .html, open in a browser
        RETURN;
    END;

    IF @Recipients IS NULL OR LTRIM(RTRIM(@Recipients)) = N''
        THROW 51102, 'Recipients are required when @Send = 1.', 1;

    EXEC msdb.dbo.sp_send_dbmail
         @profile_name     = @ProfileName,
         @recipients       = @Recipients,
         @subject          = @Subject,
         @body             = @Html,
         @body_format      = 'HTML',
         @file_attachments = @AttachmentPaths;

    SELECT N'Finance email submitted to Database Mail.' AS StatusMessage, @Subject AS EmailSubject;
END;
GO

/* =====================================================================
   4. KAMBA EMAIL: Core view + Interoperability chart
   Reads dw.vw_KPI_Interoperability (currently the PLACEHOLDER view above).
   @KambaMonth: any date inside the wanted month; NULL = latest month not later than the Core window's month.
   ===================================================================== */
CREATE OR ALTER PROCEDURE dw.usp_KAMBA_SummaryEmail
    @Recipients       NVARCHAR(MAX)  = NULL,
    @Send             BIT            = 0,
    @ProfileName      SYSNAME        = NULL,
    @LogoUrl          NVARCHAR(500)  = NULL,
    @DashboardUrl     NVARCHAR(1000) = NULL,
    @AttachmentPaths  NVARCHAR(MAX)  = NULL,
    @KambaMonth       DATE           = NULL,
    @AllowPlaceholder BIT            = 0
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @PageTop NVARCHAR(MAX), @CoreBody NVARCHAR(MAX), @PageBottom NVARCHAR(MAX),
            @Subject NVARCHAR(255), @CurrentRange NVARCHAR(40), @CurrentEnd DATE;

    EXEC dw.usp_Core_EmailBlocks
         @TeamName = N'KAMBA', @LogoUrl = @LogoUrl, @DashboardUrl = @DashboardUrl,
         @PageTop = @PageTop OUTPUT, @CoreBody = @CoreBody OUTPUT, @PageBottom = @PageBottom OUTPUT,
         @Subject = @Subject OUTPUT, @CurrentRange = @CurrentRange OUTPUT, @CurrentEnd = @CurrentEnd OUTPUT;

    /* ---------- Interoperability data ---------- */
    DECLARE @Month DATE;
    SET @Month = COALESCE(DATEFROMPARTS(YEAR(@KambaMonth), MONTH(@KambaMonth), 1),
                          (SELECT MAX(MonthStart) FROM dw.vw_KPI_Interoperability
                           WHERE MonthStart <= DATEFROMPARTS(YEAR(@CurrentEnd), MONTH(@CurrentEnd), 1)));

    DECLARE @Flow TABLE
    (
        Ord INT, Lbl NVARCHAR(100), Sub NVARCHAR(100),
        Cnt BIGINT, Val DECIMAL(38,4), PCnt BIGINT, PVal DECIMAL(38,4), IsPh BIT,
        ChgC DECIMAL(19,4), ChgV DECIMAL(19,4),
        CntText NVARCHAR(30), ValText NVARCHAR(30), CntH NVARCHAR(10), ValH NVARCHAR(10),
        PillC NVARCHAR(40), FgC NVARCHAR(7), BgC NVARCHAR(7),
        PillV NVARCHAR(40), FgV NVARCHAR(7), BgV NVARCHAR(7)
    );
    INSERT INTO @Flow (Ord, Lbl, Sub, Cnt, Val, PCnt, PVal, IsPh)
    SELECT FlowOrder, FlowLabel, FlowSub,
           COALESCE(TransactionCount, 0), COALESCE(TransactionValue, 0),
           PreviousTransactionCount, PreviousTransactionValue, COALESCE(IsPlaceholder, 0)
    FROM dw.vw_KPI_Interoperability
    WHERE MonthStart = @Month;

    DECLARE @FlowN INT = (SELECT COUNT(*) FROM @Flow);
    IF @FlowN = 0
        THROW 51201, 'dw.vw_KPI_Interoperability has no rows for the requested month.', 1;

    DECLARE @IsPh BIT = CASE WHEN EXISTS (SELECT 1 FROM @Flow WHERE IsPh = 1) THEN 1 ELSE 0 END;
    IF @Send = 1 AND @IsPh = 1 AND @AllowPlaceholder = 0
        THROW 51202, 'dw.vw_KPI_Interoperability still returns illustrative data. Replace the view, or pass @AllowPlaceholder = 1 to send anyway.', 1;

    DECLARE @MaxC DECIMAL(38,4) = (SELECT MAX(Cnt) FROM @Flow),
            @MaxV DECIMAL(38,4) = (SELECT MAX(Val) FROM @Flow);
    IF @MaxC IS NULL OR @MaxC = 0 SET @MaxC = 1;

    UPDATE @Flow SET
        Lbl     = REPLACE(REPLACE(REPLACE(REPLACE(Lbl, N'&', N'&amp;'), N'<', N'&lt;'), N'>', N'&gt;'), NCHAR(8594), N'&rarr;'),
        Sub     = REPLACE(REPLACE(REPLACE(REPLACE(Sub, N'&', N'&amp;'), N'<', N'&lt;'), N'>', N'&gt;'), NCHAR(8594), N'&rarr;'),
        ChgC    = 100.0 * (Cnt - PCnt) / NULLIF(PCnt, 0),
        ChgV    = 100.0 * (Val - PVal) / NULLIF(PVal, 0),
        CntText = CASE WHEN Cnt >= 1000000 THEN FORMAT(Cnt / 1000000.0, 'N2', 'en-US') + N'M'
                       WHEN Cnt >= 1000    THEN FORMAT(Cnt / 1000.0, 'N1', 'en-US') + N'K'
                       ELSE FORMAT(Cnt, 'N0', 'en-US') END,
        ValText = CASE WHEN Val >= 1000000000 THEN FORMAT(CAST(Val AS FLOAT) / 1000000000.0, 'N2', 'en-US') + N'B'
                       WHEN Val >= 1000000    THEN FORMAT(CAST(Val AS FLOAT) / 1000000.0, 'N1', 'en-US') + N'M'
                       WHEN Val >= 1000       THEN FORMAT(CAST(Val AS FLOAT) / 1000.0, 'N1', 'en-US') + N'K'
                       ELSE FORMAT(Val, 'N0', 'en-US') END,
        CntH    = CONVERT(NVARCHAR(10), CONVERT(INT, CASE WHEN 130.0 * Cnt / @MaxC < 2 THEN 2.0 ELSE 130.0 * Cnt / @MaxC END)),
        ValH    = CONVERT(NVARCHAR(10), CONVERT(INT, CASE WHEN 130.0 * Val / @MaxV < 2 THEN 2.0 ELSE 130.0 * Val / @MaxV END));

    UPDATE @Flow SET
        PillC = CASE WHEN ChgC IS NULL THEN N'n/a' WHEN ChgC >= 0 THEN N'&#9650; +' + FORMAT(ChgC, 'N2', 'en-US') + N'%' ELSE N'&#9660; ' + FORMAT(ChgC, 'N2', 'en-US') + N'%' END,
        FgC   = CASE WHEN ChgC IS NULL THEN N'#6B7287' WHEN ChgC >= 0 THEN N'#12873F' ELSE N'#C62828' END,
        BgC   = CASE WHEN ChgC IS NULL THEN N'#EEF0F4' WHEN ChgC >= 0 THEN N'#E6F5EC' ELSE N'#FCE9E9' END,
        PillV = CASE WHEN ChgV IS NULL THEN N'n/a' WHEN ChgV >= 0 THEN N'&#9650; +' + FORMAT(ChgV, 'N2', 'en-US') + N'%' ELSE N'&#9660; ' + FORMAT(ChgV, 'N2', 'en-US') + N'%' END,
        FgV   = CASE WHEN ChgV IS NULL THEN N'#6B7287' WHEN ChgV >= 0 THEN N'#12873F' ELSE N'#C62828' END,
        BgV   = CASE WHEN ChgV IS NULL THEN N'#EEF0F4' WHEN ChgV >= 0 THEN N'#E6F5EC' ELSE N'#FCE9E9' END;

    DECLARE
        @MonthLabel NVARCHAR(30) = FORMAT(@Month, 'MMMM yyyy', 'en-US'),
        @FlowNText  NVARCHAR(10) = CONVERT(NVARCHAR(10), @FlowN),
        @TotCnt     DECIMAL(38,4) = (SELECT SUM(Cnt) FROM @Flow),
        @TotVal     DECIMAL(38,4) = (SELECT SUM(Val) FROM @Flow),
        @ColCells NVARCHAR(MAX), @LblCells NVARCHAR(MAX), @StatRows NVARCHAR(MAX),
        @Badge NVARCHAR(MAX), @TotText NVARCHAR(MAX), @Insights NVARCHAR(MAX),
        @Sp NVARCHAR(MAX) = N'<tr><td height="16" style="font-size:1px;line-height:16px;mso-line-height-rule:exactly;">&nbsp;</td></tr>' + NCHAR(10);

    /* grouped columns: volume (amber) + value (navy), each scaled to its own maximum */
    SELECT @ColCells = STRING_AGG(CONVERT(NVARCHAR(MAX),
        N'<td width="' + CONVERT(NVARCHAR(10), CONVERT(DECIMAL(5,1), 100.0 / @FlowN)) + N'%" valign="bottom" align="center" style="padding:0 4px;">' +
        N'<table role="presentation" cellpadding="0" cellspacing="0" border="0" align="center"><tr>' +
        N'<td valign="bottom" align="center" style="padding:0 6px;"><div style="font-family:Arial,Helvetica,sans-serif;font-size:13px;font-weight:bold;color:#1B1F32;padding-bottom:4px;">' + CntText +
        N'</div><table role="presentation" cellpadding="0" cellspacing="0" border="0" width="56" align="center"><tr><td width="56" height="' + CntH +
        N'" bgcolor="#FFB400" style="background-color:#FFB400;border-radius:8px 8px 3px 3px;font-size:1px;line-height:1px;mso-line-height-rule:exactly;">&nbsp;</td></tr></table></td>' +
        N'<td valign="bottom" align="center" style="padding:0 6px;"><div style="font-family:Arial,Helvetica,sans-serif;font-size:13px;font-weight:bold;color:#1B1F32;padding-bottom:4px;">' + ValText +
        N'</div><table role="presentation" cellpadding="0" cellspacing="0" border="0" width="56" align="center"><tr><td width="56" height="' + ValH +
        N'" bgcolor="#1B1F32" style="background-color:#1B1F32;border-radius:8px 8px 3px 3px;font-size:1px;line-height:1px;mso-line-height-rule:exactly;">&nbsp;</td></tr></table></td>' +
        N'</tr></table></td>'), N'') WITHIN GROUP (ORDER BY Ord)
    FROM @Flow;

    SELECT @LblCells = STRING_AGG(CONVERT(NVARCHAR(MAX),
        N'<td width="' + CONVERT(NVARCHAR(10), CONVERT(DECIMAL(5,1), 100.0 / @FlowN)) + N'%" align="center" valign="top" style="padding:10px 4px 0;font-family:Arial,Helvetica,sans-serif;">' +
        N'<div style="font-size:15px;font-weight:bold;color:#1B1F32;">' + Lbl + N'</div>' +
        N'<div style="font-size:12px;color:#6B7287;padding-top:2px;">' + Sub + N'</div></td>'), N'') WITHIN GROUP (ORDER BY Ord)
    FROM @Flow;

    /* stat tiles: one row per flow, Volume + Value with MoM chips */
    SELECT @StatRows = STRING_AGG(CONVERT(NVARCHAR(MAX),
        N'<tr><td width="50%" valign="top" style="padding:0 4px 8px 0;">' +
        N'<table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%" bgcolor="#F9FAFC" style="background-color:#F9FAFC;border:1px solid #E8EAF0;border-radius:12px;"><tr><td style="padding:12px 14px;font-family:Arial,Helvetica,sans-serif;">' +
        N'<div style="font-size:11px;letter-spacing:1px;color:#6B7287;font-weight:bold;text-transform:uppercase;">' + Lbl + N' &middot; Volume</div>' +
        N'<div style="font-size:24px;line-height:30px;font-weight:bold;color:#1B1F32;padding:4px 0 6px;">' + CntText + N'</div>' +
        N'<span style="display:inline-block;font-size:12px;font-weight:bold;color:' + FgC + N';background-color:' + BgC + N';border-radius:10px;padding:3px 9px;">' + PillC + N'</span>' +
        N'<span style="font-size:11px;color:#6B7287;"> MoM</span></td></tr></table></td>' +
        N'<td width="50%" valign="top" style="padding:0 0 8px 4px;">' +
        N'<table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%" bgcolor="#F9FAFC" style="background-color:#F9FAFC;border:1px solid #E8EAF0;border-radius:12px;"><tr><td style="padding:12px 14px;font-family:Arial,Helvetica,sans-serif;">' +
        N'<div style="font-size:11px;letter-spacing:1px;color:#6B7287;font-weight:bold;text-transform:uppercase;">' + Lbl + N' &middot; Value</div>' +
        N'<div style="font-size:24px;line-height:30px;font-weight:bold;color:#1B1F32;padding:4px 0 6px;">' + ValText + N' <span style="font-size:12px;font-weight:normal;color:#6B7287;">JOD</span></div>' +
        N'<span style="display:inline-block;font-size:12px;font-weight:bold;color:' + FgV + N';background-color:' + BgV + N';border-radius:10px;padding:3px 9px;">' + PillV + N'</span>' +
        N'<span style="font-size:11px;color:#6B7287;"> MoM</span></td></tr></table></td></tr>'), N'') WITHIN GROUP (ORDER BY Ord)
    FROM @Flow;

    SET @Badge = CASE WHEN @IsPh = 1
        THEN N'<span style="display:inline-block;font-family:Arial,Helvetica,sans-serif;font-size:11px;font-weight:bold;color:#8A6200;background-color:#FFF4D6;border:1px solid #F3DC9B;border-radius:999px;padding:4px 12px;">Illustrative data</span>'
        ELSE N'<span style="display:inline-block;font-family:Arial,Helvetica,sans-serif;font-size:11px;font-weight:bold;color:#6B7287;background-color:#ffffff;border:1px solid #E8EAF0;border-radius:999px;padding:4px 12px;">CliQ &#8644; JoMoPay</span>' END;

    SET @TotText =
        CASE WHEN @TotCnt >= 1000000 THEN FORMAT(@TotCnt / 1000000.0, 'N2', 'en-US') + N'M'
             WHEN @TotCnt >= 1000    THEN FORMAT(@TotCnt / 1000.0, 'N1', 'en-US') + N'K'
             ELSE FORMAT(@TotCnt, 'N0', 'en-US') END
        + N'</b> transactions &middot; <b style="color:#1B1F32;">'
        + CASE WHEN @TotVal >= 1000000000 THEN FORMAT(CAST(@TotVal AS FLOAT) / 1000000000.0, 'N2', 'en-US') + N'B'
               WHEN @TotVal >= 1000000    THEN FORMAT(CAST(@TotVal AS FLOAT) / 1000000.0, 'N1', 'en-US') + N'M'
               WHEN @TotVal >= 1000       THEN FORMAT(CAST(@TotVal AS FLOAT) / 1000.0, 'N1', 'en-US') + N'K'
               ELSE FORMAT(@TotVal, 'N0', 'en-US') END
        + N' JOD';

    SET @Insights =
        CAST(N'' AS NVARCHAR(MAX)) +
        /* section header */
        N'<tr><td style="border-bottom:3px solid #FFB400;padding:4px 2px 10px;font-family:Arial,Helvetica,sans-serif;">' +
        N'<div style="font-family:Arial,Helvetica,sans-serif;font-size:22px;font-weight:bold;color:#1B1F32;">KAMBA <span style="color:#E39F00;">insights</span></div>' +
        N'<div style="font-family:Arial,Helvetica,sans-serif;font-size:13px;color:#6B7287;padding-top:2px;">Monthly performance &ndash; ' + @MonthLabel + N'</div>' +
        N'</td></tr>' + NCHAR(10) + @Sp +
        /* interoperability card */
        N'<tr><td bgcolor="#ffffff" style="background-color:#ffffff;border:1px solid #E8EAF0;border-left:5px solid #FFB400;border-radius:18px;padding:22px 20px 16px;font-family:Arial,Helvetica,sans-serif;">' + NCHAR(10) +
        N'<table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%"><tr>' +
        N'<td style="font-family:Arial,Helvetica,sans-serif;font-size:20px;font-weight:bold;color:#1B1F32;">Interoperability</td>' +
        N'<td align="right">' + @Badge + N'</td></tr></table>' + NCHAR(10) +
        /* flow nodes */
        N'<table role="presentation" cellpadding="0" cellspacing="0" border="0" align="center" style="margin:16px auto 14px;"><tr>' +
        N'<td align="center" bgcolor="#F6F7FA" style="background-color:#F6F7FA;border:1px solid #E8EAF0;border-radius:14px;padding:10px 22px;font-family:Arial,Helvetica,sans-serif;"><div style="font-size:16px;font-weight:bold;color:#1B1F32;">Banks</div><div style="font-size:12px;color:#6B7287;">CliQ</div></td>' +
        N'<td align="center" style="padding:0 14px;font-family:Arial,Helvetica,sans-serif;font-size:24px;color:#E39F00;">&#8646;</td>' +
        N'<td align="center" bgcolor="#F6F7FA" style="background-color:#F6F7FA;border:1px solid #E8EAF0;border-radius:14px;padding:10px 22px;font-family:Arial,Helvetica,sans-serif;"><div style="font-size:16px;font-weight:bold;color:#1B1F32;">PSPs</div><div style="font-size:12px;color:#6B7287;">JoMoPay wallets</div></td>' +
        N'</tr></table>' + NCHAR(10) +
        /* chart */
        N'<table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%"><tr>' + COALESCE(@ColCells, N'') + N'</tr>' +
        N'<tr><td colspan="' + @FlowNText + N'" height="1" bgcolor="#CBD0DC" style="background-color:#CBD0DC;font-size:1px;line-height:1px;mso-line-height-rule:exactly;">&nbsp;</td></tr>' +
        N'<tr>' + COALESCE(@LblCells, N'') + N'</tr></table>' + NCHAR(10) +
        /* legend */
        N'<div align="center" style="font-family:Arial,Helvetica,sans-serif;font-size:12px;font-weight:bold;color:#3C4257;padding:14px 0 2px;">' +
        N'<span style="color:#FFB400;">&#9632;</span> Transaction volume &nbsp;&nbsp;&nbsp; <span style="color:#1B1F32;">&#9632;</span> Transaction value (JOD)</div>' +
        N'<div align="center" style="font-family:Arial,Helvetica,sans-serif;font-size:11px;color:#6B7287;padding:0 0 16px;">Bars are scaled independently for volume and value.</div>' + NCHAR(10) +
        /* stats */
        N'<table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%" style="border-top:1px solid #E8EAF0;"><tr><td height="14" style="font-size:1px;line-height:14px;">&nbsp;</td></tr></table>' +
        N'<table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%">' + COALESCE(@StatRows, N'') + N'</table>' + NCHAR(10) +
        N'<div align="center" style="font-family:Arial,Helvetica,sans-serif;font-size:13px;color:#6B7287;padding:6px 0 2px;">Total across both directions: <b style="color:#1B1F32;">' + @TotText + N'</b></div>' + NCHAR(10) +
        N'</td></tr>' + NCHAR(10) + @Sp +
        N'<tr><td style="padding:0 4px 4px;font-family:Arial,Helvetica,sans-serif;font-size:11px;line-height:17px;color:#6f7271;">KAMBA figures cover the calendar month shown; the Core view above uses the rolling reporting window. MoM = month over month.</td></tr>' + NCHAR(10) + @Sp;

    DECLARE @Html NVARCHAR(MAX) = @PageTop + @CoreBody + @Insights + @PageBottom;
    SET @Subject = REPLACE(@Subject, N'| KAMBA |', N'| KAMBA | ' + @MonthLabel + N' |');

    /* ---------- Preview or send ---------- */
    IF @Send = 0
    BEGIN
        SELECT @Subject AS EmailSubject, @CurrentRange AS CoreWindow, @MonthLabel AS KambaMonth,
               @IsPh AS UsesPlaceholderData,
               @Html AS EmailHTML;
        RETURN;
    END;

    IF @Recipients IS NULL OR LTRIM(RTRIM(@Recipients)) = N''
        THROW 51203, 'Recipients are required when @Send = 1.', 1;

    EXEC msdb.dbo.sp_send_dbmail
         @profile_name     = @ProfileName,
         @recipients       = @Recipients,
         @subject          = @Subject,
         @body             = @Html,
         @body_format      = 'HTML',
         @file_attachments = @AttachmentPaths;

    SELECT N'KAMBA email submitted to Database Mail.' AS StatusMessage, @Subject AS EmailSubject;
END;
GO

/* ---------- TEST (run in this order) ----------
-- 1) Preview only (sends nothing): copy EmailHTML, save as .html, open in a browser
EXEC dw.usp_Finance_SummaryEmail @Send = 0;
EXEC dw.usp_KAMBA_SummaryEmail   @Send = 0;

-- 2) With logo + dashboard button
EXEC dw.usp_Finance_SummaryEmail @Send = 0,
     @LogoUrl = N'https://YOUR-HOST/jopacc-logo.png',
     @DashboardUrl = N'https://app.powerbi.com/groups/.../reports/...';

-- 3) A specific month
EXEC dw.usp_Finance_SummaryEmail @Send = 0, @FinanceMonth = '2026-10-01';

-- 4) Send to yourself first
EXEC dw.usp_Finance_SummaryEmail @Recipients = N'you@jopacc.com.jo', @Send = 1,
     @DashboardUrl = N'https://app.powerbi.com/...';
EXEC dw.usp_KAMBA_SummaryEmail   @Recipients = N'you@jopacc.com.jo', @Send = 1,
     @DashboardUrl = N'https://app.powerbi.com/...', @AllowPlaceholder = 1;   -- only while the view is a placeholder

-- Reconciliation
--   Finance preview column Diff_TotalVsBanksPlusPSPs should be 0.
--   Core totals: SELECT CurrentTotalTransactionCount, CurrentTotalTransactionValue FROM dw.vw_Core_PeriodSummary;
*/