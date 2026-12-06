# SQL Server connection (added)

Parameters (Transform data > Manage Parameters): `ServerName` = `localhost\MSSQLSERVER01`, `DatabaseName` = `ERM Data`.
All nine SQL tables use `Sql.Database(ServerName, DatabaseName)` (Import mode), so Data source settings > Data sources in current file now lists the server. Change server/database by editing the two parameters.

Tables read from SQL (schema taken from the original Desktop-generated model in `_backup_original_sql_model/`, not re-verified against your server):
dbo.FactTransactions, dbo.TransactionType, dbo.DimDirection, dbo.DimDate, eccu.FactTable, eccu.DimLookup, eccu.DimBanks, cliq.DimParticipants, cliq.DimFees.

## Still inline (NOT yet SQL-driven)
DimParticipant, DimSource, DimFlowGroup, FactRevenue, FactRevenuePM, FactSourceRevenue, FactFlow, ReportPeriod, CliQFeeCharging.
These feed every visual and were typed in from the HTML artefact. Making them SQL-driven needs the revenue rules, see the list sent with this delivery.

## Report spacing pass (second delivery)
Container padding set to 0 on every text box, card, table and chart (shape/line/image containers untouched). Widened kpi_rev_value (182 to 200, JOD label moved to x=426), hdr_team, hdr_title and footnote boxes so text is not clipped. No Sankey visual exists in this project: the flow chart is a native stacked bar.
