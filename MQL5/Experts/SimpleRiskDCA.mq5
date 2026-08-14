#property copyright "Copyright 2026 tranminhhuu"
#property link      "https://github.com/tranminhhuu/mt5-simple-dca-ea"
#property version   "1.00"
#property strict
#property description "Educational risk-bounded DCA EA for MetaTrader 5"

#include <Trade/Trade.mqh>

input group "Identity"
input ulong           InpMagic                  = 26081401;
input ENUM_TIMEFRAMES InpSignalTimeframe        = PERIOD_H1;

input group "Signal"
input int             InpFastEmaPeriod          = 20;
input int             InpSlowEmaPeriod          = 50;
input ENUM_TIMEFRAMES InpConfirmTimeframe       = PERIOD_H4;
input int             InpAtrPeriod              = 14;
input bool            InpAllowBuy               = true;
input bool            InpAllowSell              = true;

input group "Campaign risk"
input double          InpCampaignRiskPct        = 1.00;
input int             InpMaxLayers              = 3;
input double          InpLayerRiskWeight        = 1.00;
input double          InpDcaSpacingAtr           = 0.80;
input double          InpStopAtr                 = 2.50;
input double          InpTargetRewardRisk        = 1.50;
input double          InpMaxSpreadPoints         = 80.0;

input group "Execution"
input int             InpDeviationPoints        = 20;
input bool            InpCloseOnTrendFlip        = true;

CTrade trade;
int g_fastSignal = INVALID_HANDLE;
int g_slowSignal = INVALID_HANDLE;
int g_fastConfirm = INVALID_HANDLE;
int g_slowConfirm = INVALID_HANDLE;
int g_atr = INVALID_HANDLE;
datetime g_lastBar = 0;

struct CampaignView
{
   int direction;
   int layers;
   double volume;
   double weightedEntry;
   double lastEntry;
};

double NormalizePrice(const double price)
{
   const double tick = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   const int digits = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   if(tick <= 0.0)
      return NormalizeDouble(price, digits);
   return NormalizeDouble(MathRound(price / tick) * tick, digits);
}

double NormalizeVolumeDown(const double requested)
{
   const double minimum = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   const double maximum = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   const double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(step <= 0.0 || requested < minimum)
      return 0.0;
   const double sized = MathFloor((MathMin(requested, maximum) + 1e-12) / step) * step;
   return NormalizeDouble(sized, 8);
}

bool ReadValue(const int handle, const int shift, double &value)
{
   if(handle == INVALID_HANDLE || BarsCalculated(handle) <= shift)
      return false;
   double data[1];
   if(CopyBuffer(handle, 0, shift, 1, data) != 1 || !MathIsValidNumber(data[0]))
      return false;
   value = data[0];
   return true;
}

int TrendDirection()
{
   double fastSignal, slowSignal, fastConfirm, slowConfirm;
   if(!ReadValue(g_fastSignal, 1, fastSignal) || !ReadValue(g_slowSignal, 1, slowSignal) ||
      !ReadValue(g_fastConfirm, 1, fastConfirm) || !ReadValue(g_slowConfirm, 1, slowConfirm))
      return 0;
   if(fastSignal > slowSignal && fastConfirm > slowConfirm)
      return 1;
   if(fastSignal < slowSignal && fastConfirm < slowConfirm)
      return -1;
   return 0;
}

CampaignView CurrentCampaign()
{
   CampaignView view;
   view.direction = 0;
   view.layers = 0;
   view.volume = 0.0;
   view.weightedEntry = 0.0;
   view.lastEntry = 0.0;
   datetime latest = 0;

   for(int i = PositionsTotal() - 1; i >= 0; --i)
   {
      const ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || PositionGetString(POSITION_SYMBOL) != _Symbol ||
         (ulong)PositionGetInteger(POSITION_MAGIC) != InpMagic)
         continue;
      const ENUM_POSITION_TYPE type = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      const int direction = type == POSITION_TYPE_BUY ? 1 : -1;
      if(view.direction != 0 && view.direction != direction)
         continue;
      const double volume = PositionGetDouble(POSITION_VOLUME);
      const double entry = PositionGetDouble(POSITION_PRICE_OPEN);
      const datetime opened = (datetime)PositionGetInteger(POSITION_TIME);
      view.direction = direction;
      view.weightedEntry += entry * volume;
      view.volume += volume;
      view.layers++;
      if(opened >= latest)
      {
         latest = opened;
         view.lastEntry = entry;
      }
   }
   if(view.volume > 0.0)
      view.weightedEntry /= view.volume;
   return view;
}

double RiskMoneyForVolume(const int direction, const double entry, const double stop, const double volume)
{
   double profit = 0.0;
   const ENUM_ORDER_TYPE type = direction > 0 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
   if(volume <= 0.0 || !OrderCalcProfit(type, _Symbol, volume, entry, stop, profit))
      return 0.0;
   return MathAbs(profit);
}

double CampaignOpenRiskMoney()
{
   double total = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; --i)
   {
      const ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || PositionGetString(POSITION_SYMBOL) != _Symbol ||
         (ulong)PositionGetInteger(POSITION_MAGIC) != InpMagic)
         continue;
      const ENUM_POSITION_TYPE type = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      const int direction = type == POSITION_TYPE_BUY ? 1 : -1;
      const double stop = PositionGetDouble(POSITION_SL);
      if(stop <= 0.0)
         return DBL_MAX;
      total += RiskMoneyForVolume(direction, PositionGetDouble(POSITION_PRICE_OPEN), stop,
                                  PositionGetDouble(POSITION_VOLUME));
   }
   return total;
}

double SizeFromRemainingRisk(const int direction, const double entry, const double stop)
{
   const double equity = AccountInfoDouble(ACCOUNT_EQUITY);
   const double budget = equity * InpCampaignRiskPct / 100.0;
   const double remaining = budget - CampaignOpenRiskMoney();
   if(remaining <= 0.0)
      return 0.0;
   const double oneLotRisk = RiskMoneyForVolume(direction, entry, stop, 1.0);
   if(oneLotRisk <= 0.0)
      return 0.0;
   return NormalizeVolumeDown((remaining / oneLotRisk) * InpLayerRiskWeight);
}

bool SpreadAcceptable()
{
   MqlTick tick;
   return SymbolInfoTick(_Symbol, tick) && tick.ask > tick.bid &&
          (tick.ask - tick.bid) / _Point <= InpMaxSpreadPoints;
}

bool OpenLayer(const int direction, const double atr, const int layer)
{
   MqlTick tick;
   if(!SymbolInfoTick(_Symbol, tick) || tick.ask <= tick.bid || !SpreadAcceptable())
      return false;
   const double entry = direction > 0 ? tick.ask : tick.bid;
   const double rawStop = entry - direction * InpStopAtr * atr;
   const double stop = NormalizePrice(rawStop);
   const double riskDistance = MathAbs(entry - stop);
   if(riskDistance <= 0.0)
      return false;
   const double target = NormalizePrice(entry + direction * InpTargetRewardRisk * riskDistance);
   const double volume = SizeFromRemainingRisk(direction, entry, stop);
   if(volume <= 0.0)
   {
      Print("DCA_BLOCK insufficient_remaining_risk layer=", layer);
      return false;
   }

   trade.SetExpertMagicNumber(InpMagic);
   trade.SetDeviationInPoints(InpDeviationPoints);
   trade.SetTypeFillingBySymbol(_Symbol);
   const string comment = StringFormat("SimpleRiskDCA L%d", layer);
   const bool sent = direction > 0
                     ? trade.Buy(volume, _Symbol, 0.0, stop, target, comment)
                     : trade.Sell(volume, _Symbol, 0.0, stop, target, comment);
   if(!sent)
      PrintFormat("DCA_SEND_FAILED layer=%d retcode=%u reason=%s", layer,
                  trade.ResultRetcode(), trade.ResultRetcodeDescription());
   else
      PrintFormat("DCA_ACCEPTED layer=%d direction=%d volume=%.4f order=%I64u deal=%I64u",
                  layer, direction, volume, trade.ResultOrder(), trade.ResultDeal());
   return sent;
}

void CloseCampaign(const string reason)
{
   for(int i = PositionsTotal() - 1; i >= 0; --i)
   {
      const ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || PositionGetString(POSITION_SYMBOL) != _Symbol ||
         (ulong)PositionGetInteger(POSITION_MAGIC) != InpMagic)
         continue;
      if(!trade.PositionClose(ticket, InpDeviationPoints))
         PrintFormat("DCA_CLOSE_FAILED ticket=%I64u reason=%s retcode=%u", ticket, reason,
                     trade.ResultRetcode());
   }
}

bool IsNewSignalBar()
{
   const datetime bar = iTime(_Symbol, InpSignalTimeframe, 0);
   if(bar <= 0 || bar == g_lastBar)
      return false;
   g_lastBar = bar;
   return true;
}

int OnInit()
{
   if(InpFastEmaPeriod <= 0 || InpSlowEmaPeriod <= InpFastEmaPeriod || InpAtrPeriod <= 0 ||
      InpCampaignRiskPct <= 0.0 || InpCampaignRiskPct > 5.0 || InpMaxLayers < 1 ||
      InpDcaSpacingAtr <= 0.0 || InpStopAtr <= 0.0 || InpTargetRewardRisk <= 0.0)
      return INIT_PARAMETERS_INCORRECT;

   g_fastSignal = iMA(_Symbol, InpSignalTimeframe, InpFastEmaPeriod, 0, MODE_EMA, PRICE_CLOSE);
   g_slowSignal = iMA(_Symbol, InpSignalTimeframe, InpSlowEmaPeriod, 0, MODE_EMA, PRICE_CLOSE);
   g_fastConfirm = iMA(_Symbol, InpConfirmTimeframe, InpFastEmaPeriod, 0, MODE_EMA, PRICE_CLOSE);
   g_slowConfirm = iMA(_Symbol, InpConfirmTimeframe, InpSlowEmaPeriod, 0, MODE_EMA, PRICE_CLOSE);
   g_atr = iATR(_Symbol, InpSignalTimeframe, InpAtrPeriod);
   if(g_fastSignal == INVALID_HANDLE || g_slowSignal == INVALID_HANDLE ||
      g_fastConfirm == INVALID_HANDLE || g_slowConfirm == INVALID_HANDLE || g_atr == INVALID_HANDLE)
      return INIT_FAILED;
   trade.SetAsyncMode(false);
   trade.SetExpertMagicNumber(InpMagic);
   PrintFormat("DCA_INIT symbol=%s magic=%I64u risk_pct=%.2f max_layers=%d", _Symbol, InpMagic,
               InpCampaignRiskPct, InpMaxLayers);
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   if(g_fastSignal != INVALID_HANDLE) IndicatorRelease(g_fastSignal);
   if(g_slowSignal != INVALID_HANDLE) IndicatorRelease(g_slowSignal);
   if(g_fastConfirm != INVALID_HANDLE) IndicatorRelease(g_fastConfirm);
   if(g_slowConfirm != INVALID_HANDLE) IndicatorRelease(g_slowConfirm);
   if(g_atr != INVALID_HANDLE) IndicatorRelease(g_atr);
}

void OnTick()
{
   if(!IsNewSignalBar())
      return;
   double atr = 0.0;
   if(!ReadValue(g_atr, 1, atr) || atr <= 0.0)
      return;

   const int trend = TrendDirection();
   const CampaignView campaign = CurrentCampaign();
   if(campaign.layers > 0)
   {
      if(InpCloseOnTrendFlip && trend != 0 && trend != campaign.direction)
      {
         CloseCampaign("TREND_FLIP");
         return;
      }
      if(campaign.layers >= InpMaxLayers || trend != campaign.direction)
         return;
      MqlTick tick;
      if(!SymbolInfoTick(_Symbol, tick))
         return;
      const double price = campaign.direction > 0 ? tick.bid : tick.ask;
      const bool adverseSpacing = campaign.direction > 0
                                  ? price <= campaign.lastEntry - InpDcaSpacingAtr * atr
                                  : price >= campaign.lastEntry + InpDcaSpacingAtr * atr;
      if(adverseSpacing)
         OpenLayer(campaign.direction, atr, campaign.layers + 1);
      return;
   }

   if((trend > 0 && InpAllowBuy) || (trend < 0 && InpAllowSell))
      OpenLayer(trend, atr, 1);
}
