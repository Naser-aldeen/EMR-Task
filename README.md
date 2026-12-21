# Executive Monthly Report (EMR) — End-to-End Automated Reporting Solution

An end-to-end **Executive Monthly Report (EMR)** solution built during the **JoPACC Data Analytics & Business Intelligence (DA&BI) Internship** (Nov – Dec 2026) for JoPACC's **Finance** and **Knowledge Management & Business Analytics (KMBA)** teams.

> **Key Engineering Highlight:** Because live production tables were not accessible to interns, the **`EMR_Data` Data Warehouse was designed and built from scratch using realistic, internally consistent dummy data** (daily granularity, Star Schema, loaded via SSIS) so the entire reporting pipeline — SQL views, automated Database Mail HTML digests, reconciliation checks, and Power BI semantic models — works end-to-end and can be repointed directly to live warehouse tables.

---

## Architecture Overview

```mermaid
flowchart LR
    A["Dummy Source Data<br/>(Daily Granularity, 2026)"] --> B["SSIS ETL"]
    B --> C["SQL Server Data Warehouse<br/>(EMR_Data — Star Schema)"]
    C --> D["T-SQL Reporting Layer<br/>(dw.vw_Core_* / dw.vw_Fin_* / dw.vw_KPI_* / dw.vw_PBI_*)"]
    D --> E["Automated QA &<br/>Reconciliation Checks"]
    D --> F["T-SQL Stored Procedures<br/>+ Database Mail (HTML Digests)"]
    D --> G["Power BI Reports<br/>(PBIP / TMDL — Finance & KMBA)"]
```

---

## Automated Executive Email Previews

Both executive digests are generated dynamically in **SQL Server** using modular T-SQL Stored Procedures (`dw.usp_Core_EmailBlocks`, `dw.usp_Finance_SummaryEmail`, `dw.usp_KAMBA_SummaryEmail`) and delivered via **Database Mail**. Each email combines a shared all-systems executive core with team-specific insights and a direct link to the Power BI dashboard.

| Finance Executive Monthly Email (`Finance.html`) | KMBA Executive Monthly Email (`Kamba.html`) |
| :---: | :---: |
| ![Finance Executive Email Preview](assets/finance_email_preview.png) | ![KMBA Executive Email Preview](assets/kmba_email_preview.png) |

---

## Data Warehouse Design (`EMR_Data`)

Built from scratch on **Microsoft SQL Server** with a single shared date dimension and daily granularity to support weekly (Sunday–Thursday), monthly, and yearly reporting.

| Layer | Database Objects | Purpose |
| --- | --- | --- |
| **Base Star Schema** | `dbo.DimDate`, `dbo.FactTransactions`, `dbo.TransactionType`, `cliq.DimParticipants`, `cliq.DimFees`, `eccu.FactTable`, `eccu.DimBanks`, `eccu.DimLookup` | Core fact & dimension tables for CliQ, JoMoPay, and ECCU (dummy data shaped like production DWH) |
| **Configuration Tables** | `dw.PBI_Settings`, `dw.PBI_EccuFee` | Parameterized reporting month, cheque fee (JOD 0.30), and lookup fee rates — editable without altering views |
| **Core Views** | `dw.vw_Core_PeriodSummary`, `dw.vw_Core_ReportingWindow`, `dw.vw_Core_SystemComparison`, `dw.vw_Core_SystemDaily` | Shared all-systems summary feeding both audiences consistently |
| **Finance Views** | `dw.vw_Fin_BankRevenue`, `dw.vw_Fin_CliqFees`, `dw.vw_Fin_CliqTransactionMix`, `dw.vw_Fin_ECCUFees`, `dw.vw_Fin_PSPRevenue`, `dw.vw_Fin_RevenueMonthly`, `dw.vw_Fin_TotalRevenue` | Audited revenue calculations, bank/PSP market share, and rankings |
| **KMBA / KPI Views** | `dw.vw_KPI_IPS`, `dw.vw_KPI_CliqJomopay`, `dw.vw_KPI_ECCU`, `dw.vw_KPI_Interoperability` | 22 KPIs restructured into 5 clear sections (IPS, CliQ, JoMoPay, Interoperability, ECCU) |
| **Power BI Semantic Views** | `dw.vw_PBI_*` ([`EMR_PowerBI_Views.sql`](EMR%20Task/views/EMR_PowerBI_Views.sql)) | Dedicated reporting layer powering both Finance and KMBA Power BI models |
| **Email Automation** | `dw.usp_Core_EmailBlocks`, `dw.usp_Finance_SummaryEmail`, `dw.usp_KAMBA_SummaryEmail` ([`JoPACC_Executive_Report.sql`](EMR%20Task/store%20procedure/JoPACC_Executive_Report.sql)) | Modular HTML builder + Database Mail sender with preview mode (`@Send = 0`) and placeholder guards |

---

## Core Business Rules & Quality Controls

- **CliQ Revenue (Zero Double Counting):** Calculated on the **Debit side only** across chargeable transaction types (`B2B`, `B2C`, `C2B`), matched against 100 value tariff bands in `cliq.DimFees`.
- **ECCU Revenue:** JOD 0.30 per successful cheque plus additional service fees driven by `eccu.FactTable.IDLookup` (never double-counted).
- **Participant Classification:** The 9 mobile PSPs (mPSPs) are tracked separately from commercial banks.
- **Month-over-Month Safety:** Comparisons return `NULL` (rather than misleading full figures) when a prior comparison month has no data.
- **Pre-Send Guards & Reconciliation:** [`EMR_PowerBI_Checks.sql`](EMR%20Task/views/EMR_PowerBI_Checks.sql) verifies that `Total Revenue = Sum(Banks) + Sum(PSPs)` with zero variance, and `usp_KAMBA_SummaryEmail` refuses to send while `IsPlaceholder = 1` unless explicitly overridden.

---

## Repository Contents

| Folder / File | Description |
| --- | --- |
| [`docs/JoPACC_EMR_Documentation.docx`](docs/JoPACC_EMR_Documentation.docx) | Full technical & functional documentation covering both internship phases |
| [`docs/JoPACC_EMR_GoLive_Handover.docx`](docs/JoPACC_EMR_GoLive_Handover.docx) | Go-Live handover guide and checklist for repointing to live DWH tables |
| [`docs/ERM Presentation.html`](docs/ERM%20Presentation.html) | Interactive stakeholder presentation deck |
| [`EMR Task/Data BackUp/EMRBackupData.bak`](EMR%20Task/Data%20BackUp/EMRBackupData.bak) | SQL Server `EMR_Data` database backup |
| [`EMR Task/EMR Project Plan/`](EMR%20Task/EMR%20Project%20Plan/) | Project plan, stakeholder requirements sample, and requirements traceability matrix |
| [`EMR Task/views/`](EMR%20Task/views/) | [`EMR_PowerBI_Views.sql`](EMR%20Task/views/EMR_PowerBI_Views.sql) and [`EMR_PowerBI_Checks.sql`](EMR%20Task/views/EMR_PowerBI_Checks.sql) |
| [`EMR Task/SQLQuery/`](EMR%20Task/SQLQuery/) | [`Finance_KPIs_SQL_audited.sql`](EMR%20Task/SQLQuery/Finance_KPIs_SQL_audited.sql) and [`KPI's Query.sql`](EMR%20Task/SQLQuery/KPI's%20Query.sql) |
| [`EMR Task/store procedure/`](EMR%20Task/store%20procedure/) | [`JoPACC_Executive_Report.sql`](EMR%20Task/store%20procedure/JoPACC_Executive_Report.sql) plus rendered [`Finance.html`](EMR%20Task/store%20procedure/Finance.html) and [`Kamba.html`](EMR%20Task/store%20procedure/Kamba.html) previews |
| [`EMR Task/EMR HTML Templet/`](EMR%20Task/EMR%20HTML%20Templet/) | Approved standalone HTML email design mockups (`Finance_Team.html`, `KMBA_Monthly_Performance.html`, `Summary_system.html`) |
| [`EMR Task/Power BI Files/`](EMR%20Task/Power%20BI%20Files/) | PBIP/TMDL Power BI projects for [`FINANCE_POWER_BI_REPORT`](EMR%20Task/Power%20BI%20Files/FINANCE_POWER_BI_REPORT/) and [`KMBA_POWER_BI_REPORT`](EMR%20Task/Power%20BI%20Files/KMBA_POWER_BI_REPORT/) + [`KMBA_Theme.json`](EMR%20Task/Power%20BI%20Files/KMBA_Theme.json) |

---

## How to Run Locally

1. **Restore Database:** Restore [`EMRBackupData.bak`](EMR%20Task/Data%20BackUp/EMRBackupData.bak) into SQL Server (2017+) as `EMR_Data`.
2. **Deploy Views & Run QA:** Execute [`EMR_PowerBI_Views.sql`](EMR%20Task/views/EMR_PowerBI_Views.sql) followed by [`EMR_PowerBI_Checks.sql`](EMR%20Task/views/EMR_PowerBI_Checks.sql) in SSMS.
3. **Preview or Send Executive Emails:** Run [`JoPACC_Executive_Report.sql`](EMR%20Task/store%20procedure/JoPACC_Executive_Report.sql), then preview safely with `@Send = 0`:
   ```sql
   EXEC dw.usp_Finance_SummaryEmail @Send = 0;
   EXEC dw.usp_KAMBA_SummaryEmail   @Send = 0;
   ```
   Set `@Send = 1` with `@Recipients` and `@ProfileName` to dispatch via SQL Server Database Mail.
4. **Open Dashboards:** Open `FINANCE_POWER_BI_REPORT` and `KMBA_POWER_BI_REPORT` (`.pbip`) in Power BI Desktop and point the SQL Server connection to your `EMR_Data` instance.
