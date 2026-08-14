from pathlib import Path


SOURCE = (Path(__file__).parents[1] / "MQL5" / "Experts" / "SimpleRiskDCA.mq5").read_text(encoding="utf-8")


def test_campaign_has_bounded_layers():
    assert "InpMaxLayers" in SOURCE
    assert "campaign.layers >= InpMaxLayers" in SOURCE


def test_no_martingale_multiplier():
    assert "MathPow" not in SOURCE
    assert "InpLayerRiskWeight" in SOURCE


def test_size_uses_order_calc_profit_and_remaining_campaign_risk():
    assert "OrderCalcProfit" in SOURCE
    assert "budget - CampaignOpenRiskMoney()" in SOURCE


def test_final_prices_are_tick_normalized_before_sizing():
    normalize = SOURCE.index("const double stop = NormalizePrice(rawStop)")
    sizing = SOURCE.index("SizeFromRemainingRisk(direction, entry, stop)")
    assert normalize < sizing


def test_closed_bars_drive_signal_and_atr():
    assert "ReadValue(g_fastSignal, 1" in SOURCE
    assert "ReadValue(g_atr, 1" in SOURCE


def test_magic_and_symbol_scope_positions():
    assert SOURCE.count("PositionGetString(POSITION_SYMBOL) != _Symbol") >= 3
    assert SOURCE.count("PositionGetInteger(POSITION_MAGIC)") >= 3


def test_spread_and_parameter_guards_exist():
    assert "SpreadAcceptable()" in SOURCE
    assert "INIT_PARAMETERS_INCORRECT" in SOURCE
