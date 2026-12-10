# EazyScalper v1.3.1 — entry diagnostics

This diagnostic-only branch is based on `feature/eazyscalper-v1.3-reliability`. It does not change entry indicators, thresholds, stop/target distances, the lot-risk formula, or risk limits.

## Added
- `InpDiagnosticLog`, enabled by default.
- Separate CSV: `EazyScalper_Diagnostics_<symbol>.csv`, written to MT5 **Common Files**.
- Directional setup failures (`SETUP_REJECT`) with the full failed-condition checklist.
- Passed setups blocked by open-position, session, spread, daily-loss, loss-streak, or news filters (`BLOCKED_OPEN_LIMIT`, `ENTRY_BLOCKED`).
- Sizing and execution outcomes: `LOT_REJECT`, `RISK_CALC_FAIL`, `RISK_VERIFY_FAIL`, `HARD_RISK_REJECT`, `MARGIN_REJECT`, `ORDER_REJECT`, and `ENTRY_ACCEPTED`.
- Rows include timestamp, mode, direction, price, ATR, raw and normalized lot, broker minimum and step, target risk, one-lot risk, estimated stop risk, hard cap, spread, and reason.

## Interpretation
- `SETUP_REJECT` means a directional setup failed one or more required conditions; it is not necessarily an order that would otherwise have been placed.
- The existing news filter is skipped in Strategy Tester, as in v1.3.
- Risk is estimated from requested entry and stop prices. Actual fills, slippage, gaps, commissions, and execution conditions can change realized loss.
- A full-year test can create a sizeable CSV because directional setups are logged on each newly evaluated bar.
- The original learning journal remains separate.

## Validation
1. Compile `Experts/EazyScalper_v1.3.1.mq5` in MetaEditor.
2. Run the same EURUSD M5 dates and settings as the earlier v1.2/v1.3 tests.
3. Share `EazyScalper_Diagnostics_EURUSD.csv` from MT5 Common Files for analysis.
4. Keep strategy and risk inputs unchanged during this diagnostic run.
