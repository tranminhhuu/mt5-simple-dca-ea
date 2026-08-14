# MT5 Simple Risk-Bounded DCA EA

An educational MetaTrader 5 Expert Advisor demonstrating a small, auditable DCA
campaign with explicit risk limits. It is intentionally independent from any
private trading system.

## What it does

- Uses closed-bar EMA 20/50 alignment on H1 and H4 for direction.
- Opens at most one decision per H1 bar.
- Adds only after price moves adversely by a configurable ATR distance.
- Caps the number of layers and the total open campaign risk.
- Calculates volume with `OrderCalcProfit` after the stop is normalized to the
  symbol tick size.
- Reconstructs campaign state from broker positions after terminal restart.
- Filters positions by both symbol and magic number.
- Optionally closes the campaign after a confirmed multi-timeframe trend flip.

This is **not martingale**: later layers do not automatically increase in size.
The default layer weight is `1.0`, and every new layer must fit inside the
remaining campaign risk budget.

## Install

1. Copy `MQL5/Experts/SimpleRiskDCA.mq5` into the terminal's `MQL5/Experts`
   directory.
2. Compile it with MetaEditor.
3. Attach it to a demo chart.
4. Load `presets/demo.set` or configure the inputs manually.
5. Enable Algo Trading only after checking the symbol's contract size, minimum
   volume, spread and stop-level rules.

## Safety notes

- Demo and educational use only; no profitability is claimed.
- DCA can accumulate correlated exposure during persistent trends.
- A broker can fill beyond a requested stop during gaps or fast markets.
- `InpCampaignRiskPct` is a budget estimate based on current equity and broker
  profit calculations, not a guarantee of maximum realized loss.
- Use a unique magic number for every independent chart/account strategy.

## Development

Run the source-contract tests:

```bash
python -m pip install pytest
pytest -q
```

The tests verify essential invariants such as bounded layers, closed-bar data,
symbol/magic isolation, tick-normalized stops, and campaign-level risk sizing.
They are intentionally runnable without broker credentials or a MetaTrader
terminal session.

## Contributing

Issues and pull requests are welcome. Please describe the broker model, symbol,
timeframe and exact reproduction steps. New behavior should include a test or a
clear manual validation procedure.

## License

MIT. See [LICENSE](LICENSE).
