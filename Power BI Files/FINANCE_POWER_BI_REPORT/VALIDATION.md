# Validation report

## Actually done (structural, scripted)
- 70 JSON files parse; model.tmdl references all 10 table files; 5 relationships point at existing columns; 87 lineage tags unique.
- 43 measures: every Table[Column] and [Measure] reference in the DAX resolves to a defined object.
- 62 visuals: 66 Entity/Property references resolve to the model; every column selector matches a query reference in its own visual; all visuals sit inside the 1440 x 2260 page; logo and both icons exist on disk.

## Simulated (Python re-implementation of the DAX logic against the inline data) – 50/50 pass
Total / ECCU / CliQ revenue, prior month, net change, MoM %, fee-charging %, source totals and deltas, and for all 29 participants: revenue, vs-Sep, share %, rank and rank move; bank and PSP totals and shares. Only exception: PSP delta total +323 vs printed +324 (rounding in the artefact).
This is **not** a DAX test.

## NOT done
- The project has **not been opened in Power BI Desktop**. TMDL parsing, visual JSON property names (shapes made from text boxes, card/table/bar-chart formatting, conditional colours, selectors) and rendering are unverified. If Desktop reports a visual it cannot load, send me the message and I will correct that visual.
- DAX has not been executed. Row heights, column widths and fonts in the two tables may need small manual tuning.
