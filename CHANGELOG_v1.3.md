# EazyScalper v1.3 reliability baseline

This branch adds a separate v1.3 EA file. The original `Experts/EazyScalper_v1.2.mq5` on `main` is unchanged.

## Changes

- Adds `InpUseRecovery`, default **false**, so recovery lot multiplication is disabled during controlled testing.
- Calculates monetary stop risk with MT5 `OrderCalcProfit` using the actual requested entry and stop prices.
- Fails closed if monetary risk cannot be calculated; it no longer falls back to the fixed-lot input.
- Floors volume to the broker's volume step and uses step-derived precision.
- Skips trades when the permitted volume is below the broker's minimum rather than silently rounding up.
- Applies `InpHardRiskPct` to both fixed-lot and risk-based sizing.
- Checks trade-server retcodes after entry, partial-close, stop-modification, time-stop close, and daily-loss close requests.

## Important testing notes

- This is a source patch only. It has **not** been compiled in MetaEditor or run in Strategy Tester.
- The risk estimate is based on the requested entry and stop prices; actual fills can differ because of slippage, gaps, commissions, and execution conditions.
- Partial closing remains unavailable when the position cannot be split into two broker-valid volumes. The EA will skip that partial close rather than submit an invalid volume.
- No entry indicators, signal thresholds, stop/target ATR multiples, session filters, or exit trigger thresholds were optimized in this reliability pass.

## Validation sequence

1. Compile `Experts/EazyScalper_v1.3.mq5` in MetaEditor and send any compiler errors.
2. Run the same EURUSD M5 date range and tester settings as the v1.2 baseline, keeping recovery disabled.
3. Compare trade count, net profit, profit factor, drawdown, average win/loss, and the Journal/Experts logs.
4. Do not use live funds until the EA has passed compile checks and extensive demo-forward testing.
