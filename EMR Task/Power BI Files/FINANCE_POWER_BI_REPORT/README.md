# Finance Team – JoPACC Executive Weekly Report (Power BI PBIP rebuild)

Rebuilt from `Finance_Team.html` (the only HTML artefact in the zip). Open **`Finance_report.pbip`** in Power BI Desktop, click **Refresh** once (data is inline, no server needed), then **File → Save as → .pbix**.

## What is in the model (all data embedded as inline Power Query tables)
| Table | Grain | Source in artefact |
|---|---|---|
| DimParticipant | 29 rows (20 banks, 9 mPSPs) | Revenue by bank / PSP tables |
| FactRevenue | participant x stream (ECCU / CliQ), October 2026 | bank and PSP tables |
| FactRevenuePM | participant, September 2026 (= October − printed "vs Sep") | "vs Sep" columns |
| DimSource, FactSourceRevenue | 6 revenue sources, Oct + Sep | Sankey right side, "What changed" chart |
| DimFlowGroup, FactFlow | 6 payer groups x 6 sources | Sankey (see decisions) |
| ReportPeriod | 1 row: month labels, subtitle, YoY % | header, chips |
| CliQFeeCharging | 1 row: 379.5K / 5.06M txns, 110.8M / 527.7M JOD | CliQ fee-charging card |
| _Measures | 43 DAX measures (folders 01–05) | all KPI, rank, colour, caption logic |

## Page layout (1440 x 2260, Fit to width – same coordinates as the HTML at 1440 px)
Header card · Total-revenue KPI (value, ECCU+CliQ caption, MoM and YoY chips) · CliQ fee-charging card (two %, two bars) · "Where each dinar comes from" · "What changed vs September" · Revenue by bank (20 rows + total) · Revenue by PSP (9 rows + total) · footnote. 62 visuals; cards use a two-layer amber/white rounded shape to reproduce the amber bottom edge.

## Decisions you should know about
1. **SQL-bound tables removed from the model.** The original DimDate / FactTransactions / eccu * / cliq * definitions are preserved untouched in `_backup_original_sql_model/`. `.pbi/cache.abf` was deleted (it described the old model).
2. **Sankey is not a native Power BI visual.** It is replaced by a native stacked bar (payer group x source) plus a source summary table. To use a real Sankey, add one from AppSource and bind Source = DimFlowGroup[FlowGroup], Destination = DimSource[Source], Weight = [Flow Revenue].
3. **Payer-group x source split is derived.** The HTML only draws it as ribbons. Per-bank CliQ and ECCU totals are exact; the ECCU split across the five services was read from ribbon heights (about ±40 JOD per ribbon) and scaled so every row and column total matches the printed numbers. Source totals (e.g. Cheque 59,120) are chosen inside the printed rounding (59.1K).
4. **Three 1-JOD rounding repairs** so ECCU + CliQ equals printed revenue and the printed totals (56,113 bank CliQ): Bank of Jordan CliQ +1, Standard Chartered CliQ +1, Arab Jordan Investment Bank CliQ −1.
5. **PSP "vs Sep" total** shows +323 here (sum of the nine printed rows); the artefact prints +324. The headline +3,769 net change matches.
6. **YoY +7.4% is stored as given and labelled illustrative** (the artefact says so). No last-year revenue was invented.
7. **Total row label** shows Power BI's default "Total" instead of "Total banks / Total PSPs".
8. **Not reproduced:** the soft amber glow at the right of the header, drop shadows are approximated, Inter font replaced by Segoe UI.

## Not tested in Power BI Desktop
See `VALIDATION.md`.
