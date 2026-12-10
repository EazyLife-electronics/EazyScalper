//+------------------------------------------------------------------+
//|                                              EazyScalper_v1.3.3.mq5 |
//|  Trend-pullback scalper with LEARNING MODE:                       |
//|   - live checklist of every condition (what the bot sees)         |
//|   - plain-English reason for every entry and exit                 |
//|   - arrows/labels on the chart, CSV decision journal              |
//|   - Bollinger Bands and candlestick patterns (info or required)   |
//|  Plus: capped recovery, live trailing, ADX filter, partial close, |
//|  news filter, margin checks.                                      |
//|  Attach to EURUSD, M5 chart. Test on DEMO first.                  |
//+------------------------------------------------------------------+
#property copyright "EazyLife"
#property version   "1.33"
#property strict

#include <Trade/Trade.mqh>

//--- how an extra tool is used
enum ENUM_CONFIRM
{
   CONF_OFF      = 0,   // Off
   CONF_INFO     = 1,   // Info only (shown and logged, does NOT affect trading)
   CONF_REQUIRED = 2    // Required (trade only if it agrees)
};

//--- General
input group "General"
input long   InpMagic            = 520001;      // Magic number
input string InpComment          = "EazyScalper";
input int    InpDeviationPts     = 20;          // Max slippage (points)

//--- Learning mode
input group "Learning mode"
input bool   InpShowPanel        = true;        // Show live checklist panel on chart
input bool   InpShowIndicators   = true;        // Add EMA, Bollinger, RSI, ADX to the chart
input bool   InpMarkTrades       = true;        // Draw arrows/labels for entries and exits
input bool   InpJournal          = true;        // Write decision journal (CSV) and explain in Experts log
input bool   InpDiagnosticLog    = true;        // Write detailed entry rejection diagnostics to a separate CSV
input ENUM_CONFIRM InpBBMode     = CONF_INFO;   // Bollinger Bands check
input int    InpBBPeriod         = 20;          // Bollinger period
input double InpBBDeviation      = 2.0;         // Bollinger deviation
input ENUM_CONFIRM InpCandleMode = CONF_INFO;   // Candlestick pattern check

//--- Trend filter (higher timeframe)
input group "Trend filter (higher timeframe)"
input ENUM_TIMEFRAMES InpTrendTF = PERIOD_H1;   // Trend timeframe
input int    InpTrendFast        = 50;          // Fast EMA
input int    InpTrendSlow        = 200;         // Slow EMA

//--- Entry (chart timeframe)
input group "Entry (chart timeframe)"
input int    InpPullbackEMA      = 20;          // Pullback EMA
input int    InpATRPeriod        = 14;          // ATR period
input int    InpRSIPeriod        = 14;          // RSI period
input double InpRSIBuyMin        = 50.0;        // Buy: RSI must be above
input double InpRSIBuyMax        = 70.0;        // Buy: RSI must be below
input double InpRSISellMax       = 50.0;        // Sell: RSI must be below
input double InpRSISellMin       = 30.0;        // Sell: RSI must be above
input int    InpMinScore         = 2;           // Min trend score (0-3)

//--- Market state filter (ADX)
input group "Market state filter (ADX)"
input bool   InpUseADX           = true;        // Use ADX filter
input int    InpADXPeriod        = 14;          // ADX period
input double InpMinADX           = 20.0;        // Min ADX (below = choppy market, skip)

//--- Filters
input group "Filters"
input int    InpMaxSpreadPts     = 20;          // Max spread (points) to enter
input int    InpStartHour        = 7;           // Session start (server hour)
input int    InpEndHour          = 20;          // Session end (server hour)

//--- News filter (live/demo only, calendar does not work in tester)
input group "News filter (live/demo only)"
input bool   InpUseNewsFilter    = true;        // Block entries around news
input ENUM_CALENDAR_EVENT_IMPORTANCE InpNewsImportance = CALENDAR_IMPORTANCE_HIGH; // Min importance to block
input int    InpNewsMinsBefore   = 30;          // Minutes before news
input int    InpNewsMinsAfter    = 15;          // Minutes after news

//--- Stops and live management
input group "Stops and live management"
input double InpSLATR            = 1.5;         // SL = ATR x this
input double InpTPATR            = 2.0;         // TP = ATR x this
input double InpBEATR            = 1.0;         // Breakeven after ATR x this profit
input int    InpBELockPts        = 20;          // Points locked at breakeven
input int    InpTrailBars        = 5;           // Trail behind swing of last N bars
input double InpTrailBufATR      = 0.10;        // Buffer beyond swing (ATR x this)
input int    InpMaxHoldMinutes   = 240;         // Close trade after this many minutes (0 = off)

//--- Partial close
input group "Partial close"
input bool   InpUsePartial       = true;        // Close part of the trade at breakeven trigger
input double InpPartialPct       = 50.0;        // % of volume to close (skipped if lot too small to split)

//--- Position sizing
input group "Position sizing"
input bool   InpUseFixedLot      = false;       // Use fixed lot instead of risk %
input double InpFixedLot         = 0.01;        // Fixed lot
input double InpRiskPct          = 0.5;         // Risk per trade (% of balance)
input double InpHardRiskPct      = 1.5;         // Skip trade if real risk is above this % (small accounts)
input double InpMaxLot           = 1.00;        // Hard cap on lot size

//--- Capped recovery
input group "Capped recovery"
input double InpRecoveryMult     = 1.5;         // Lot multiplier per recovery step
input int    InpMaxRecoverySteps = 2;           // Max recovery steps (then back to base lot)
input bool   InpUseRecovery      = false;       // Disabled by default for controlled testing

//--- Safety
input group "Safety"
input double InpMaxDailyLossPct  = 3.0;         // Stop for the day at this daily loss (%)
input int    InpPauseAfterLosses = 4;           // Stop for the day after N losses in a row
input int    InpMaxOpenTrades    = 1;           // Max open trades for this EA
input double InpFreeMarginMult   = 3.0;         // Free margin must be at least this x margin needed
input double InpMinMarginLevel   = 300.0;       // Min margin level % when trades are open

CTrade trade;

int hTrendFast = INVALID_HANDLE;
int hTrendSlow = INVALID_HANDLE;
int hEMA       = INVALID_HANDLE;
int hATR       = INVALID_HANDLE;
int hRSI       = INVALID_HANDLE;
int hADX       = INVALID_HANDLE;
int hBB        = INVALID_HANDLE;

datetime lastBarTime = 0;

//--- run-scoped logging (each tester/live initialization gets its own files)
string g_runId = "";
string g_partialKeyPrefix = "EZS_P_";

//--- news cache
datetime newsLastCheck   = 0;
bool     newsBlockCache  = false;
string   newsInfoCache   = "";

//--- learning mode state
string   lastDecision    = "No trade yet.";
int      indWin[];
string   indName[];

//--- what the bot "sees" on the last closed bar
struct Setup
{
   int    dir;      // +1 buy, -1 sell, 0 none
   bool   pass;     // all required conditions met
   int    score;    // trend score 0-3
   double atr;
   double adx;
   double rsi;
   double ema;
   string lines;    // checklist for the panel
   string why;      // plain-English reason (only when pass)
   string bbText;
   string patText;
};

//+------------------------------------------------------------------+
bool InTesterNoVisual()
{
   return (MQLInfoInteger(MQL_TESTER) && !MQLInfoInteger(MQL_VISUAL_MODE));
}

//+------------------------------------------------------------------+
void AddChartIndicator(int handle, int window)
{
   if(handle == INVALID_HANDLE) return;
   if(!ChartIndicatorAdd(0, window, handle)) return;

   int total = ChartIndicatorsTotal(0, window);
   if(total <= 0) return;
   string nm = ChartIndicatorName(0, window, total - 1);

   int n = ArraySize(indWin);
   ArrayResize(indWin, n + 1);
   ArrayResize(indName, n + 1);
   indWin[n]  = window;
   indName[n] = nm;
}

//+------------------------------------------------------------------+
void AddChartIndicators()
{
   AddChartIndicator(hEMA, 0);
   AddChartIndicator(hBB, 0);

   int w = (int)ChartGetInteger(0, CHART_WINDOWS_TOTAL);
   AddChartIndicator(hRSI, w);

   w = (int)ChartGetInteger(0, CHART_WINDOWS_TOTAL);
   AddChartIndicator(hADX, w);
}

//+------------------------------------------------------------------+
void RemoveChartIndicators()
{
   for(int i = ArraySize(indWin) - 1; i >= 0; i--)
      ChartIndicatorDelete(0, indWin[i], indName[i]);
   ArrayResize(indWin, 0);
   ArrayResize(indName, 0);
}

//+------------------------------------------------------------------+
int OnInit()
{
   hTrendFast = iMA(_Symbol, InpTrendTF, InpTrendFast, 0, MODE_EMA, PRICE_CLOSE);
   hTrendSlow = iMA(_Symbol, InpTrendTF, InpTrendSlow, 0, MODE_EMA, PRICE_CLOSE);
   hEMA       = iMA(_Symbol, _Period, InpPullbackEMA, 0, MODE_EMA, PRICE_CLOSE);
   hATR       = iATR(_Symbol, _Period, InpATRPeriod);
   hRSI       = iRSI(_Symbol, _Period, InpRSIPeriod, PRICE_CLOSE);
   hADX       = iADX(_Symbol, _Period, InpADXPeriod);
   hBB        = iBands(_Symbol, _Period, InpBBPeriod, 0, InpBBDeviation, PRICE_CLOSE);

   if(hTrendFast == INVALID_HANDLE || hTrendSlow == INVALID_HANDLE ||
      hEMA == INVALID_HANDLE || hATR == INVALID_HANDLE ||
      hRSI == INVALID_HANDLE || hADX == INVALID_HANDLE || hBB == INVALID_HANDLE)
   {
      Print("EazyScalper: failed to create indicator handles");
      return INIT_FAILED;
   }

   trade.SetExpertMagicNumber(InpMagic);
   trade.SetDeviationInPoints(InpDeviationPts);
   trade.SetTypeFillingBySymbol(_Symbol);

   InitRunLogs();

   if(InpShowIndicators && !InTesterNoVisual())
      AddChartIndicators();

   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   RemoveChartIndicators();

   if(hTrendFast != INVALID_HANDLE) IndicatorRelease(hTrendFast);
   if(hTrendSlow != INVALID_HANDLE) IndicatorRelease(hTrendSlow);
   if(hEMA       != INVALID_HANDLE) IndicatorRelease(hEMA);
   if(hATR       != INVALID_HANDLE) IndicatorRelease(hATR);
   if(hRSI       != INVALID_HANDLE) IndicatorRelease(hRSI);
   if(hADX       != INVALID_HANDLE) IndicatorRelease(hADX);
   if(hBB        != INVALID_HANDLE) IndicatorRelease(hBB);
   Comment("");
}

//+------------------------------------------------------------------+
bool GetBuf(int handle, int shift, double &value, int bufferIndex = 0)
{
   double b[1];
   if(CopyBuffer(handle, bufferIndex, shift, 1, b) != 1) return false;
   value = b[0];
   return true;
}

//+------------------------------------------------------------------+
int CountOpenPositions()
{
   int n = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      n++;
   }
   return n;
}

//+------------------------------------------------------------------+
bool IsPositionOpen(ulong positionId)
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      if((ulong)PositionGetInteger(POSITION_IDENTIFIER) == positionId) return true;
   }
   return false;
}

//+------------------------------------------------------------------+
//| Realized P/L today for this EA and symbol                        |
//+------------------------------------------------------------------+
double RealizedToday()
{
   datetime dayStart = iTime(_Symbol, PERIOD_D1, 0);
   if(!HistorySelect(dayStart, TimeCurrent())) return 0.0;

   double sum = 0.0;
   int total = HistoryDealsTotal();
   for(int i = 0; i < total; i++)
   {
      ulong t = HistoryDealGetTicket(i);
      if(t == 0) continue;
      if(HistoryDealGetInteger(t, DEAL_MAGIC) != InpMagic) continue;
      if(HistoryDealGetString(t, DEAL_SYMBOL) != _Symbol) continue;
      sum += HistoryDealGetDouble(t, DEAL_PROFIT)
           + HistoryDealGetDouble(t, DEAL_SWAP)
           + HistoryDealGetDouble(t, DEAL_COMMISSION)
           + HistoryDealGetDouble(t, DEAL_FEE);
   }
   return sum;
}

//+------------------------------------------------------------------+
double FloatingPL()
{
   double sum = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      sum += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
   }
   return sum;
}

//+------------------------------------------------------------------+
//| True when the daily loss limit has been hit                      |
//+------------------------------------------------------------------+
bool DailyLossHit()
{
   double realized = RealizedToday();
   double dayStartBalance = AccountInfoDouble(ACCOUNT_BALANCE) - realized;
   if(dayStartBalance <= 0) return true;

   double pnl = realized + FloatingPL();
   double limit = -dayStartBalance * InpMaxDailyLossPct / 100.0;
   return (pnl <= limit);
}

//+------------------------------------------------------------------+
//| Consecutive losing TRADES (a trade = all deals of one position,  |
//| so a partial win plus a small final loss is judged as a whole).  |
//| Returns count and the close time of the latest closed trade.     |
//+------------------------------------------------------------------+
int ConsecutiveLosses(datetime &lastCloseTime)
{
   lastCloseTime = 0;
   if(!HistorySelect(TimeCurrent() - 60 * 86400, TimeCurrent())) return 0;

   int total = HistoryDealsTotal();

   ulong    ids[];
   double   pnl[];
   datetime ctime[];
   bool     isClosed[];
   int n = 0;

   for(int i = 0; i < total; i++)
   {
      ulong t = HistoryDealGetTicket(i);
      if(t == 0) continue;
      if(HistoryDealGetInteger(t, DEAL_MAGIC) != InpMagic) continue;
      if(HistoryDealGetString(t, DEAL_SYMBOL) != _Symbol) continue;

      long dtype = HistoryDealGetInteger(t, DEAL_TYPE);
      if(dtype != DEAL_TYPE_BUY && dtype != DEAL_TYPE_SELL) continue;

      ulong pid = (ulong)HistoryDealGetInteger(t, DEAL_POSITION_ID);

      int k = -1;
      for(int j = n - 1; j >= 0; j--)
      {
         if(ids[j] == pid) { k = j; break; }
      }
      if(k < 0)
      {
         ArrayResize(ids, n + 1);
         ArrayResize(pnl, n + 1);
         ArrayResize(ctime, n + 1);
         ArrayResize(isClosed, n + 1);
         k = n;
         ids[k] = pid;
         pnl[k] = 0.0;
         ctime[k] = 0;
         isClosed[k] = false;
         n++;
      }

      pnl[k] += HistoryDealGetDouble(t, DEAL_PROFIT)
              + HistoryDealGetDouble(t, DEAL_SWAP)
              + HistoryDealGetDouble(t, DEAL_COMMISSION)
              + HistoryDealGetDouble(t, DEAL_FEE);

      long entry = HistoryDealGetInteger(t, DEAL_ENTRY);
      if(entry == DEAL_ENTRY_OUT || entry == DEAL_ENTRY_INOUT)
      {
         isClosed[k] = true;
         ctime[k] = (datetime)HistoryDealGetInteger(t, DEAL_TIME);
      }
   }

   int c = 0;
   bool first = true;
   for(int j = n - 1; j >= 0; j--)
   {
      if(!isClosed[j]) continue;
      if(IsPositionOpen(ids[j])) continue;   // still open (maybe partially closed)

      if(first)
      {
         lastCloseTime = ctime[j];
         first = false;
      }
      if(pnl[j] < 0) c++;
      else break;
   }
   return c;
}

//+------------------------------------------------------------------+
//| Lot multiplier: boosted only for the first N losses in a row     |
//+------------------------------------------------------------------+
double RecoveryMultiplier(int losses)
{
   if(!InpUseRecovery) return 1.0;
   if(losses >= 1 && losses <= InpMaxRecoverySteps)
      return MathPow(InpRecoveryMult, losses);
   return 1.0;
}

//+------------------------------------------------------------------+
int VolumeDigits(double step)
{
   for(int digits = 0; digits <= 8; digits++)
      if(MathAbs(step - NormalizeDouble(step, digits)) < 1e-10)
         return digits;
   return 8;
}

//+------------------------------------------------------------------+
bool TradeRetcodeOK()
{
   uint rc = trade.ResultRetcode();
   return (rc == TRADE_RETCODE_DONE || rc == TRADE_RETCODE_DONE_PARTIAL ||
           rc == TRADE_RETCODE_PLACED || rc == TRADE_RETCODE_NO_CHANGES);
}

//+------------------------------------------------------------------+
double NormalizeLot(double lot)
{
   double minLot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double maxLot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double step   = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(step <= 0.0 || minLot <= 0.0 || maxLot <= 0.0 || lot <= 0.0 || InpMaxLot <= 0.0)
      return 0.0;

   lot = MathMin(lot, MathMin(InpMaxLot, maxLot));
   lot = MathFloor((lot + 1e-10) / step) * step;
   lot = NormalizeDouble(lot, VolumeDigits(step));
   if(lot < minLot - 1e-10) return 0.0;
   return lot;
}

//+------------------------------------------------------------------+
//| Calculate loss at the actual stop price in account currency      |
//+------------------------------------------------------------------+
bool RiskMoneyFor(ENUM_ORDER_TYPE type, double lot, double openPrice,
                  double stopPrice, double &riskMoney)
{
   riskMoney = 0.0;
   if(lot <= 0.0 || openPrice <= 0.0 || stopPrice <= 0.0) return false;

   double profitAtStop = 0.0;
   ResetLastError();
   if(!OrderCalcProfit(type, _Symbol, lot, openPrice, stopPrice, profitAtStop))
   {
      PrintFormat("Risk calculation failed (OrderCalcProfit). Error=%d", GetLastError());
      return false;
   }
   if(profitAtStop >= 0.0) return false;
   riskMoney = -profitAtStop;
   return (riskMoney > 0.0);
}

//+------------------------------------------------------------------+
double CalcLot(ENUM_ORDER_TYPE type, double openPrice, double stopPrice, double mult)
{
   if(InpUseFixedLot)
      return NormalizeLot(InpFixedLot * mult);

   double targetRisk = AccountInfoDouble(ACCOUNT_BALANCE) * InpRiskPct / 100.0 * mult;
   if(targetRisk <= 0.0) return 0.0;

   double oneLotRisk = 0.0;
   if(!RiskMoneyFor(type, 1.0, openPrice, stopPrice, oneLotRisk) || oneLotRisk <= 0.0)
      return 0.0;

   return NormalizeLot(targetRisk / oneLotRisk);
}

//+------------------------------------------------------------------+
//| Margin safety check before opening                               |
//+------------------------------------------------------------------+
bool MarginOK(ENUM_ORDER_TYPE type, double lot, double price, string &why)
{
   double margin = 0.0;
   if(!OrderCalcMargin(type, _Symbol, lot, price, margin))
   {
      why = "Margin calc failed";
      return false;
   }

   double freeMargin = AccountInfoDouble(ACCOUNT_MARGIN_FREE);
   if(freeMargin < margin * InpFreeMarginMult)
   {
      why = "Free margin too low";
      return false;
   }

   if(AccountInfoDouble(ACCOUNT_MARGIN) > 0.0)
   {
      double level = AccountInfoDouble(ACCOUNT_MARGIN_LEVEL);
      if(level < InpMinMarginLevel)
      {
         why = "Margin level too low";
         return false;
      }
   }
   return true;
}

//+------------------------------------------------------------------+
//| Minimum allowed distance for stops (price units)                 |
//+------------------------------------------------------------------+
double MinStopDistance()
{
   long stops  = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   long freeze = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_FREEZE_LEVEL);
   long m = MathMax(stops, freeze);
   return (double)m * _Point;
}

//+------------------------------------------------------------------+
//| Trend score 0-3 for a direction (+1 buy, -1 sell)                |
//| 1) pullback EMA slope  2) ATR not shrinking  3) swing structure  |
//| detail receives e.g. "slope+ ATR+ structure-"                    |
//+------------------------------------------------------------------+
int TrendScore(int dir, string &detail)
{
   int score = 0;
   bool a = false, b = false, c = false;

   double ema1, ema6, atr1, atr11;
   if(GetBuf(hEMA, 1, ema1) && GetBuf(hEMA, 6, ema6))
   {
      if(dir > 0 && ema1 > ema6) a = true;
      if(dir < 0 && ema1 < ema6) a = true;
   }

   if(GetBuf(hATR, 1, atr1) && GetBuf(hATR, 11, atr11))
   {
      if(atr1 >= atr11 * 0.9) b = true;
   }

   int idxRecentLow  = iLowest(_Symbol, _Period, MODE_LOW, 9, 2);
   int idxPriorLow   = iLowest(_Symbol, _Period, MODE_LOW, 20, 11);
   int idxRecentHigh = iHighest(_Symbol, _Period, MODE_HIGH, 9, 2);
   int idxPriorHigh  = iHighest(_Symbol, _Period, MODE_HIGH, 20, 11);

   if(idxRecentLow >= 0 && idxPriorLow >= 0 && idxRecentHigh >= 0 && idxPriorHigh >= 0)
   {
      double recentLow  = iLow(_Symbol, _Period, idxRecentLow);
      double priorLow   = iLow(_Symbol, _Period, idxPriorLow);
      double recentHigh = iHigh(_Symbol, _Period, idxRecentHigh);
      double priorHigh  = iHigh(_Symbol, _Period, idxPriorHigh);

      if(dir > 0 && recentLow > priorLow) c = true;
      if(dir < 0 && recentHigh < priorHigh) c = true;
   }

   if(a) score++;
   if(b) score++;
   if(c) score++;

   detail = "EMA slope" + (a ? "+" : "-") + " | ATR steady" + (b ? "+" : "-") +
            " | " + (dir > 0 ? "higher low" : "lower high") + (c ? "+" : "-");
   return score;
}

//+------------------------------------------------------------------+
//| Simple candlestick reader on the last closed bar (shift 1)       |
//| dir: +1 bullish signal, -1 bearish signal, 0 neutral             |
//+------------------------------------------------------------------+
string DetectPattern(int &dir)
{
   dir = 0;

   double o1 = iOpen(_Symbol, _Period, 1);
   double c1 = iClose(_Symbol, _Period, 1);
   double h1 = iHigh(_Symbol, _Period, 1);
   double l1 = iLow(_Symbol, _Period, 1);
   double o2 = iOpen(_Symbol, _Period, 2);
   double c2 = iClose(_Symbol, _Period, 2);

   double range = h1 - l1;
   if(range <= 0) return "none";

   double body  = MathAbs(c1 - o1);
   double upper = h1 - MathMax(o1, c1);
   double lower = MathMin(o1, c1) - l1;

   if(c2 < o2 && c1 > o1 && c1 >= o2 && o1 <= c2)
   {
      dir = +1;
      return "Bullish engulfing";
   }
   if(c2 > o2 && c1 < o1 && c1 <= o2 && o1 >= c2)
   {
      dir = -1;
      return "Bearish engulfing";
   }
   if(body > 0 && lower >= 2.0 * body && upper <= 0.5 * body)
   {
      dir = +1;
      return "Hammer (long lower wick)";
   }
   if(body > 0 && upper >= 2.0 * body && lower <= 0.5 * body)
   {
      dir = -1;
      return "Shooting star (long upper wick)";
   }
   if(body <= range * 0.10)
      return "Doji (indecision)";

   return "none";
}

//+------------------------------------------------------------------+
string Mk(bool ok)
{
   return ok ? "[OK]" : "[--]";
}

//+------------------------------------------------------------------+
void AddLine(Setup &s, string mark, string text)
{
   s.lines += mark + " " + text + "\n";
}

//+------------------------------------------------------------------+
//| Check every condition on the last closed bar. Nothing exits      |
//| early, so the panel can show exactly what passes and what fails. |
//+------------------------------------------------------------------+
bool EvaluateSetup(Setup &s)
{
   s.dir = 0;
   s.pass = false;
   s.score = 0;
   s.lines = "";
   s.why = "";
   s.bbText = "";
   s.patText = "";
   s.atr = 0; s.adx = 0; s.rsi = 0; s.ema = 0;

   double tf, ts, ema, atr, rsi, adx, pdi, mdi, bbM, bbU, bbL;
   if(!GetBuf(hTrendFast, 1, tf) || !GetBuf(hTrendSlow, 1, ts) ||
      !GetBuf(hEMA, 1, ema)      || !GetBuf(hATR, 1, atr)      ||
      !GetBuf(hRSI, 1, rsi)      ||
      !GetBuf(hADX, 1, adx, 0)   || !GetBuf(hADX, 1, pdi, 1)   || !GetBuf(hADX, 1, mdi, 2) ||
      !GetBuf(hBB, 1, bbM, 0)    || !GetBuf(hBB, 1, bbU, 1)    || !GetBuf(hBB, 1, bbL, 2) ||
      atr <= 0)
   {
      s.lines = "Waiting for indicator data...\n";
      return false;
   }

   s.atr = atr; s.adx = adx; s.rsi = rsi; s.ema = ema;

   if(tf > ts) s.dir = +1;
   else if(tf < ts) s.dir = -1;

   if(s.dir == 0)
   {
      AddLine(s, "[--]", "H1 trend: flat (no clear direction)");
      return false;
   }

   bool buy = (s.dir > 0);
   string side = buy ? "BUY" : "SELL";
   bool allOk = true;

   double o1 = iOpen(_Symbol, _Period, 1);
   double c1 = iClose(_Symbol, _Period, 1);
   double h1 = iHigh(_Symbol, _Period, 1);
   double l1 = iLow(_Symbol, _Period, 1);

   //--- 1) higher timeframe trend
   AddLine(s, "[OK]", StringFormat("Trend %s: EMA%d %s EMA%d on %s",
           buy ? "UP" : "DOWN", InpTrendFast, buy ? ">" : "<", InpTrendSlow, EnumToString(InpTrendTF)));

   //--- 2) ADX (is the market trending?)
   bool adxPart = true;
   if(InpUseADX)
   {
      bool adxOk = (adx >= InpMinADX);
      bool diOk  = buy ? (pdi > mdi) : (mdi > pdi);
      adxPart = (adxOk && diOk);
      AddLine(s, Mk(adxPart), StringFormat("ADX %.1f (min %.0f) | %s",
              adx, InpMinADX, diOk ? "DI agrees with trend" : "DI disagrees"));
      if(!adxPart) allOk = false;
   }

   //--- 3) pullback to the EMA
   bool pb = buy ? (l1 <= ema) : (h1 >= ema);
   if(buy)
      AddLine(s, Mk(pb), StringFormat("Pullback: low %s <= EMA%d %s",
              DoubleToString(l1, _Digits), InpPullbackEMA, DoubleToString(ema, _Digits)));
   else
      AddLine(s, Mk(pb), StringFormat("Pullback: high %s >= EMA%d %s",
              DoubleToString(h1, _Digits), InpPullbackEMA, DoubleToString(ema, _Digits)));
   if(!pb) allOk = false;

   //--- 4) candle closes back in trend direction
   bool cb = buy ? (c1 > ema && c1 > o1) : (c1 < ema && c1 < o1);
   AddLine(s, Mk(cb), buy ? "Bullish candle closed above the EMA" : "Bearish candle closed below the EMA");
   if(!cb) allOk = false;

   //--- 5) RSI momentum
   bool rsiOk = buy ? (rsi > InpRSIBuyMin && rsi < InpRSIBuyMax)
                    : (rsi < InpRSISellMax && rsi > InpRSISellMin);
   if(buy)
      AddLine(s, Mk(rsiOk), StringFormat("RSI %.1f (need %.0f-%.0f)", rsi, InpRSIBuyMin, InpRSIBuyMax));
   else
      AddLine(s, Mk(rsiOk), StringFormat("RSI %.1f (need %.0f-%.0f)", rsi, InpRSISellMin, InpRSISellMax));
   if(!rsiOk) allOk = false;

   //--- 6) trend score
   string scoreDetail;
   s.score = TrendScore(s.dir, scoreDetail);
   bool scOk = (s.score >= InpMinScore);
   AddLine(s, Mk(scOk), StringFormat("Trend score %d/3 (need %d): %s", s.score, InpMinScore, scoreDetail));
   if(!scOk) allOk = false;

   //--- 7) Bollinger Bands
   bool bbOk = true;
   if(InpBBMode != CONF_OFF)
   {
      bbOk = buy ? (c1 > bbM && c1 < bbU) : (c1 < bbM && c1 > bbL);
      double widthPts = (bbU - bbL) / _Point;
      string pos;
      if(c1 > bbU)      pos = "above the upper band (stretched)";
      else if(c1 < bbL) pos = "below the lower band (stretched)";
      else if(c1 > bbM) pos = "in the upper half";
      else              pos = "in the lower half";
      s.bbText = "close " + pos + ", band width " + IntegerToString((int)widthPts) + " pts";

      if(InpBBMode == CONF_REQUIRED)
      {
         AddLine(s, Mk(bbOk), "Bollinger: " + s.bbText);
         if(!bbOk) allOk = false;
      }
      else
         AddLine(s, "[i]", "Bollinger: " + s.bbText + (bbOk ? " (would agree)" : " (would disagree)"));
   }

   //--- 8) candlestick pattern
   bool patOk = true;
   if(InpCandleMode != CONF_OFF)
   {
      int pdir;
      string pat = DetectPattern(pdir);
      patOk = (pdir == s.dir);
      s.patText = pat;

      if(InpCandleMode == CONF_REQUIRED)
      {
         AddLine(s, Mk(patOk), "Candle pattern: " + pat + (patOk ? "" : " (need one in trade direction)"));
         if(!patOk) allOk = false;
      }
      else
         AddLine(s, "[i]", "Candle pattern: " + pat + (patOk ? " (would agree)" : " (would not confirm)"));
   }

   s.pass = allOk;

   //--- plain-English explanation (used for the log, journal and panel)
   if(allOk)
   {
      string w = side + " because: ";
      w += StringFormat("the %s trend is %s (EMA%d %s EMA%d). ",
                        EnumToString(InpTrendTF), buy ? "up" : "down",
                        InpTrendFast, buy ? "above" : "below", InpTrendSlow);
      if(InpUseADX)
         w += StringFormat("ADX %.1f says the market is trending, not chopping. ", adx);
      w += StringFormat("Price pulled back to EMA%d and then a %s candle closed %s it, which suggests the pullback is over. ",
                        InpPullbackEMA, buy ? "bullish" : "bearish", buy ? "above" : "below");
      w += StringFormat("RSI %.1f shows momentum %s without being overextended. ",
                        rsi, buy ? "pointing up" : "pointing down");
      w += StringFormat("Trend score %d/3 (%s).", s.score, scoreDetail);
      if(s.bbText != "") w += " Bollinger: " + s.bbText + ".";
      if(s.patText != "") w += " Candle: " + s.patText + ".";
      s.why = w;
   }

   return allOk;
}

//+------------------------------------------------------------------+
bool InSession()
{
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   if(InpStartHour <= InpEndHour)
      return (dt.hour >= InpStartHour && dt.hour < InpEndHour);
   return (dt.hour >= InpStartHour || dt.hour < InpEndHour);
}

//+------------------------------------------------------------------+
//| News filter using the MT5 economic calendar (checked once/min).  |
//| The calendar is not available in the Strategy Tester, so the     |
//| filter is skipped there.                                         |
//+------------------------------------------------------------------+
bool NewsBlocked(string &info)
{
   info = "";
   if(!InpUseNewsFilter) return false;
   if(MQLInfoInteger(MQL_TESTER)) return false;

   datetime now = TimeCurrent();
   if(newsLastCheck != 0 && (now - newsLastCheck) < 60)
   {
      info = newsInfoCache;
      return newsBlockCache;
   }

   newsLastCheck  = now;
   newsBlockCache = false;
   newsInfoCache  = "";

   string cur[2];
   cur[0] = SymbolInfoString(_Symbol, SYMBOL_CURRENCY_BASE);
   cur[1] = SymbolInfoString(_Symbol, SYMBOL_CURRENCY_PROFIT);

   datetime from = now - InpNewsMinsAfter * 60;
   datetime to   = now + InpNewsMinsBefore * 60;

   for(int c = 0; c < 2; c++)
   {
      if(c == 1 && cur[1] == cur[0]) break;
      if(StringLen(cur[c]) == 0) continue;

      MqlCalendarValue values[];
      int cnt = CalendarValueHistory(values, from, to, NULL, cur[c]);
      if(cnt <= 0) continue;

      for(int i = 0; i < cnt; i++)
      {
         MqlCalendarEvent ev;
         if(!CalendarEventById(values[i].event_id, ev)) continue;
         if(ev.importance < InpNewsImportance) continue;

         newsBlockCache = true;
         newsInfoCache  = cur[c] + " " + ev.name;
         info = newsInfoCache;
         return true;
      }
   }
   return false;
}

//+------------------------------------------------------------------+
//| Returns "" when entries are allowed, otherwise the reason        |
//+------------------------------------------------------------------+
string BlockReason(int losses, datetime lastLossClose)
{
   if(!InSession()) return "Outside session";

   long spread = SymbolInfoInteger(_Symbol, SYMBOL_SPREAD);
   if(spread > InpMaxSpreadPts)
      return "Spread too high (" + IntegerToString((int)spread) + ")";

   if(DailyLossHit()) return "Daily loss limit hit";

   if(losses >= InpPauseAfterLosses && lastLossClose >= iTime(_Symbol, PERIOD_D1, 0))
      return "Paused: loss streak";

   string newsInfo;
   if(NewsBlocked(newsInfo)) return "News: " + newsInfo;

   return "";
}

//+------------------------------------------------------------------+
//| Journal helpers                                                  |
//+------------------------------------------------------------------+
string CleanText(string t)
{
   StringReplace(t, ",", ";");
   StringReplace(t, "\r", " ");
   StringReplace(t, "\n", " | ");
   return t;
}

//+------------------------------------------------------------------+
string BuildRunId()
{
   string stamp = TimeToString(TimeLocal(), TIME_DATE | TIME_SECONDS);
   StringReplace(stamp, ".", "-");
   StringReplace(stamp, " ", "_");
   StringReplace(stamp, ":", "-");
   string mode = MQLInfoInteger(MQL_TESTER) ? "TESTER" : "LIVE";
   return mode + "_" + stamp + "_" + IntegerToString((int)GetTickCount());
}

//+------------------------------------------------------------------+
//+------------------------------------------------------------------+
//| Open a quarter/run-specific CSV segment, rotating at 20 MB.     |
//| Event time routes historical tester records to the right quarter.|
//+------------------------------------------------------------------+
#define LOG_ROTATE_BYTES 20971520

int OpenRotatingLog(string prefix, datetime eventTime, string header, string &fileName)
{
   MqlDateTime dt;
   TimeToStruct(eventTime, dt);
   int quarter = ((dt.mon - 1) / 3) + 1;
   string period = IntegerToString(dt.year) + "_Q" + IntegerToString(quarter);
   string mode = MQLInfoInteger(MQL_TESTER) ? "TESTER" : "LIVE";

   for(int part = 1; part <= 999; part++)
   {
      string suffix = (part < 10 ? "00" : (part < 100 ? "0" : "")) + IntegerToString(part);
      fileName = prefix + "_" + _Symbol + "_" + mode + "_" + g_runId + "_" + period + "_" + suffix + ".csv";

      ResetLastError();
      int h = FileOpen(fileName, FILE_READ | FILE_WRITE | FILE_CSV | FILE_ANSI |
                       FILE_SHARE_READ | FILE_COMMON, ',');
      if(h == INVALID_HANDLE)
      {
         PrintFormat("CSV segment open failed (%s). Error=%d", fileName, GetLastError());
         return INVALID_HANDLE;
      }

      ulong bytes = FileSize(h);
      if(bytes >= LOG_ROTATE_BYTES)
      {
         FileClose(h);
         continue;
      }

      if(bytes == 0)
         FileWriteString(h, header + "\r\n");

      FileSeek(h, 0, SEEK_END);
      return h;
   }

   PrintFormat("CSV rotation exhausted all segment numbers for %s.", prefix);
   return INVALID_HANDLE;
}

//+------------------------------------------------------------------+
void InitRunLogs()
{
   g_runId = BuildRunId();
   // Tester tickets may repeat between separate backtests; isolate tester state.
   // Live keys remain stable across EA restarts so partial-close idempotency is preserved.
   g_partialKeyPrefix = MQLInfoInteger(MQL_TESTER)
                        ? "EZS_PT_" + IntegerToString((long)TimeLocal()) + "_" + IntegerToString((int)GetTickCount()) + "_"
                        : "EZS_P_";
   PrintFormat("EazyScalper v1.3.3 run ID: %s | Quarterly CSV rotation enabled (20 MB segments).", g_runId);
}

//+------------------------------------------------------------------+
void Journal(string eventName, string side, double price, double lot,
             double sl, double tp, double profit, string note)
{
   if(!InpJournal) return;
   string fileName = "";
   string header = "time,run_id,mode,event,side,price,lot,sl,tp,profit,note";
   int h = OpenRotatingLog("EazyScalper_Journal", TimeCurrent(), header, fileName);
   if(h == INVALID_HANDLE) return;

   FileWrite(h, TimeToString(TimeCurrent(), TIME_DATE | TIME_SECONDS), g_runId,
             MQLInfoInteger(MQL_TESTER) ? "TESTER" : "LIVE", eventName, side,
             DoubleToString(price, _Digits), DoubleToString(lot, 2),
             DoubleToString(sl, _Digits), DoubleToString(tp, _Digits),
             DoubleToString(profit, 2), CleanText(note));
   FileClose(h);
}

//+------------------------------------------------------------------+
//| Detailed diagnostic CSV (separate from the learning journal)    |
//+------------------------------------------------------------------+
void Diagnostic(string eventName, string side, double price, double atr,
                double rawLot, double finalLot, double minLot, double step,
                double targetRisk, double oneLotRisk, double actualRisk,
                double hardCap, long spread, string detail)
{
   if(!InpDiagnosticLog) return;
   string fileName = "";
   string header = "time,run_id,mode,event,side,price,atr,raw_lot,normalized_lot,broker_min_lot,volume_step,target_risk,one_lot_risk,estimated_actual_risk,hard_risk_cap,spread_points,detail";
   int h = OpenRotatingLog("EazyScalper_Diagnostics", TimeCurrent(), header, fileName);
   if(h == INVALID_HANDLE) return;

   FileWrite(h, TimeToString(TimeCurrent(), TIME_DATE | TIME_SECONDS), g_runId,
             MQLInfoInteger(MQL_TESTER) ? "TESTER" : "LIVE", eventName, side,
             DoubleToString(price, _Digits), DoubleToString(atr, _Digits),
             DoubleToString(rawLot, 8), DoubleToString(finalLot, 8),
             DoubleToString(minLot, 8), DoubleToString(step, 8),
             DoubleToString(targetRisk, 4), DoubleToString(oneLotRisk, 4),
             DoubleToString(actualRisk, 4), DoubleToString(hardCap, 4),
             IntegerToString((int)spread), CleanText(detail));
   FileClose(h);
}

//| Chart markers                                                    |
//+------------------------------------------------------------------+
void MarkEntry(bool buy, double price, string label)
{
   if(!InpMarkTrades || InTesterNoVisual()) return;

   string id = IntegerToString((long)TimeCurrent());
   string a = "EZS_ENTRY_" + id;
   string t = "EZS_ENTRYTXT_" + id;

   if(ObjectCreate(0, a, buy ? OBJ_ARROW_BUY : OBJ_ARROW_SELL, 0, TimeCurrent(), price))
   {
      ObjectSetInteger(0, a, OBJPROP_COLOR, buy ? clrDodgerBlue : clrTomato);
      ObjectSetInteger(0, a, OBJPROP_WIDTH, 2);
   }
   if(ObjectCreate(0, t, OBJ_TEXT, 0, TimeCurrent(), price))
   {
      ObjectSetString(0, t, OBJPROP_TEXT, label);
      ObjectSetInteger(0, t, OBJPROP_COLOR, buy ? clrDodgerBlue : clrTomato);
      ObjectSetInteger(0, t, OBJPROP_FONTSIZE, 8);
      ObjectSetInteger(0, t, OBJPROP_ANCHOR, buy ? ANCHOR_LEFT_UPPER : ANCHOR_LEFT_LOWER);
   }
}

//+------------------------------------------------------------------+
void MarkExit(double price, double profit, string label)
{
   if(!InpMarkTrades || InTesterNoVisual()) return;

   string id = IntegerToString((long)TimeCurrent()) + "_" + IntegerToString((long)(price / _Point));
   string a = "EZS_EXIT_" + id;
   string t = "EZS_EXITTXT_" + id;
   color col = (profit >= 0) ? clrLimeGreen : clrOrangeRed;

   if(ObjectCreate(0, a, OBJ_ARROW, 0, TimeCurrent(), price))
   {
      ObjectSetInteger(0, a, OBJPROP_ARROWCODE, 251);
      ObjectSetInteger(0, a, OBJPROP_COLOR, col);
      ObjectSetInteger(0, a, OBJPROP_WIDTH, 2);
   }
   if(ObjectCreate(0, t, OBJ_TEXT, 0, TimeCurrent(), price))
   {
      ObjectSetString(0, t, OBJPROP_TEXT, label);
      ObjectSetInteger(0, t, OBJPROP_COLOR, col);
      ObjectSetInteger(0, t, OBJPROP_FONTSIZE, 8);
      ObjectSetInteger(0, t, OBJPROP_ANCHOR, ANCHOR_LEFT_UPPER);
   }
}

//+------------------------------------------------------------------+
//| Look for an entry on a newly closed bar                          |
//+------------------------------------------------------------------+
void CheckEntry()
{
   datetime lastClose;
   int losses = ConsecutiveLosses(lastClose);

   Setup s;
   bool setupReady = EvaluateSetup(s);
   if(!setupReady || !s.pass)
   {
      if(s.dir != 0)
      {
         string rejectedSide = (s.dir > 0) ? "BUY" : "SELL";
         Diagnostic("SETUP_REJECT", rejectedSide, 0.0, s.atr,
                    0.0, 0.0, SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN),
                    SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP),
                    0.0, 0.0, 0.0,
                    AccountInfoDouble(ACCOUNT_BALANCE) * InpHardRiskPct / 100.0,
                    SymbolInfoInteger(_Symbol, SYMBOL_SPREAD), s.lines);
      }
      return;
   }

   bool buy = (s.dir > 0);
   string side = buy ? "BUY" : "SELL";
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double price = buy ? ask : bid;
   long spread = SymbolInfoInteger(_Symbol, SYMBOL_SPREAD);
   double minLot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   double hardRiskMoney = AccountInfoDouble(ACCOUNT_BALANCE) * InpHardRiskPct / 100.0;

   if(CountOpenPositions() >= InpMaxOpenTrades)
   {
      Diagnostic("BLOCKED_OPEN_LIMIT", side, price, s.atr, 0.0, 0.0,
                 minLot, step, 0.0, 0.0, 0.0, hardRiskMoney, spread,
                 "Maximum open positions already reached.");
      return;
   }

   string block = BlockReason(losses, lastClose);
   if(block != "")
   {
      Diagnostic("ENTRY_BLOCKED", side, price, s.atr, 0.0, 0.0,
                 minLot, step, 0.0, 0.0, 0.0, hardRiskMoney, spread, block);
      return;
   }

   double minDist = MinStopDistance();
   double slDist = MathMax(s.atr * InpSLATR, minDist + _Point);
   double tpDist = MathMax(s.atr * InpTPATR, minDist + _Point);
   double mult = RecoveryMultiplier(losses);
   double sl = NormalizeDouble(buy ? price - slDist : price + slDist, _Digits);
   double tp = NormalizeDouble(buy ? price + tpDist : price - tpDist, _Digits);
   ENUM_ORDER_TYPE orderType = buy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;

   double rawLot = 0.0, targetRisk = 0.0, oneLotRisk = 0.0;
   if(InpUseFixedLot)
      rawLot = InpFixedLot * mult;
   else
   {
      targetRisk = AccountInfoDouble(ACCOUNT_BALANCE) * InpRiskPct / 100.0 * mult;
      if(targetRisk <= 0.0 ||
         !RiskMoneyFor(orderType, 1.0, price, sl, oneLotRisk) ||
         oneLotRisk <= 0.0)
      {
         Diagnostic("RISK_CALC_FAIL", side, price, s.atr, 0.0, 0.0,
                    minLot, step, targetRisk, oneLotRisk, 0.0,
                    hardRiskMoney, spread,
                    "Could not calculate one-lot stop risk or target risk was not positive.");
         Print(side, " skipped: monetary risk calculation failed.");
         return;
      }
      rawLot = targetRisk / oneLotRisk;
   }

   double lot = NormalizeLot(rawLot);
   if(lot <= 0.0)
   {
      string lotReason = StringFormat(
         "Raw lot %.8f cannot be normalized. min=%.8f step=%.8f brokerMax=%.8f userMax=%.8f. In risk mode, a raw lot below minimum means the risk budget is too small for the minimum tradable volume.",
         rawLot, minLot, step, SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX), InpMaxLot);
      Diagnostic("LOT_REJECT", side, price, s.atr, rawLot, 0.0,
                 minLot, step, targetRisk, oneLotRisk, 0.0,
                 hardRiskMoney, spread, lotReason);
      Print(side, " skipped: ", lotReason);
      return;
   }

   double realRisk = 0.0;
   if(!RiskMoneyFor(orderType, lot, price, sl, realRisk))
   {
      Diagnostic("RISK_VERIFY_FAIL", side, price, s.atr, rawLot, lot,
                 minLot, step, targetRisk, oneLotRisk, 0.0,
                 hardRiskMoney, spread,
                 "Unable to verify monetary risk for normalized volume at requested stop.");
      Print(side, " skipped: unable to verify monetary risk at the requested stop price.");
      return;
   }

   if(InpHardRiskPct <= 0.0 || realRisk > hardRiskMoney + 0.000001)
   {
      string riskReason = StringFormat("Estimated stop risk %.4f exceeds hard cap %.4f (%s lot mode).",
                                       realRisk, hardRiskMoney,
                                       InpUseFixedLot ? "fixed" : "risk-based");
      Diagnostic("HARD_RISK_REJECT", side, price, s.atr, rawLot, lot,
                 minLot, step, targetRisk, oneLotRisk, realRisk,
                 hardRiskMoney, spread, riskReason);
      PrintFormat("%s skipped: %s", side, riskReason);
      return;
   }

   string why = "";
   if(!MarginOK(orderType, lot, price, why))
   {
      Diagnostic("MARGIN_REJECT", side, price, s.atr, rawLot, lot,
                 minLot, step, targetRisk, oneLotRisk, realRisk,
                 hardRiskMoney, spread, why);
      Print(side, " skipped: ", why);
      return;
   }

   bool ok = buy ? trade.Buy(lot, _Symbol, ask, sl, tp, InpComment)
                 : trade.Sell(lot, _Symbol, bid, sl, tp, InpComment);
   if(!ok || !TradeRetcodeOK())
   {
      string orderReason = StringFormat("bool=%s retcode=%u (%s)",
                           ok ? "true" : "false", trade.ResultRetcode(),
                           trade.ResultRetcodeDescription());
      Diagnostic("ORDER_REJECT", side, price, s.atr, rawLot, lot,
                 minLot, step, targetRisk, oneLotRisk, realRisk,
                 hardRiskMoney, spread, orderReason);
      PrintFormat("%s request not confirmed: %s", side, orderReason);
      return;
   }

   string orderTrace = StringFormat("Order ticket %I64u; entry deal %I64u.",
                                    trade.ResultOrder(), trade.ResultDeal());
   Diagnostic("ENTRY_ACCEPTED", side, price, s.atr, rawLot, lot,
              minLot, step, targetRisk, oneLotRisk, realRisk,
              hardRiskMoney, spread,
              "Trade request accepted by trade server. " + orderTrace);

   string sizing;
   if(InpUseFixedLot)
      sizing = StringFormat("Fixed lot %.4f; estimated stop risk %.2f %s (hard cap %.2f%%).",
                            lot, realRisk, AccountInfoString(ACCOUNT_CURRENCY), InpHardRiskPct);
   else
      sizing = StringFormat("Risk-based lot %.4f; estimated stop risk %.2f %s (base target %.2f%%, hard cap %.2f%%).",
                            lot, realRisk, AccountInfoString(ACCOUNT_CURRENCY), InpRiskPct, InpHardRiskPct);

   string levels = StringFormat("SL %s = %.1f x ATR away, TP %s = %.1f x ATR away. After %.1f ATR profit the stop moves to breakeven and then trails behind the recent swing.",
                                DoubleToString(sl, _Digits), InpSLATR,
                                DoubleToString(tp, _Digits), InpTPATR, InpBEATR);
   string full = s.why + " " + sizing + " " + levels + " " + orderTrace;
   lastDecision = side + " at " + DoubleToString(price, _Digits) + ": " + s.why;
   Print("=== ENTRY === ", full);
   Journal("ENTRY", side, price, lot, sl, tp, 0.0, full);
   MarkEntry(buy, price, StringFormat("%s %.2f | score %d/3 | ADX %.0f RSI %.0f", side, lot, s.score, s.adx, s.rsi));
}

//| Close part of a position once (remembered across restarts)       |
//+------------------------------------------------------------------+
void DoPartialClose(ulong ticket, double volume)
{
   if(!InpUsePartial) return;

   string gv = g_partialKeyPrefix + IntegerToString((long)ticket);
   if(GlobalVariableCheck(gv)) return;                 // already done for this trade

   double step   = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   double minLot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   if(step <= 0) step = 0.01;

   double vol = MathFloor(volume * InpPartialPct / 100.0 / step) * step;
   vol = NormalizeDouble(vol, VolumeDigits(step));

   // lot too small to split: skip, and remember so we do not retry every tick
   if(vol < minLot || (volume - vol) < minLot)
   {
      GlobalVariableSet(gv, 0);
      return;
   }

   bool closeOK = trade.PositionClosePartial(ticket, vol);
   if(closeOK && TradeRetcodeOK())
   {
      GlobalVariableSet(gv, 1);
      PrintFormat("Partial close confirmed (ticket %I64u, volume %.4f). Breakeven protection was confirmed first.",
                  ticket, vol);
   }
   else
      PrintFormat("Partial close not confirmed (ticket %I64u, volume %.4f): bool=%s retcode=%u (%s). Breakeven stop remains in place; retrying on a later tick.",
                  ticket, vol, closeOK ? "true" : "false", trade.ResultRetcode(), trade.ResultRetcodeDescription());
}

//+------------------------------------------------------------------+
//| Live management: partial close, breakeven, swing trail, time stop|
//+------------------------------------------------------------------+
void ManagePositions()
{
   double atr;
   if(!GetBuf(hATR, 1, atr) || atr <= 0) return;

   double minDist = MinStopDistance();
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;

      long   type   = PositionGetInteger(POSITION_TYPE);
      double open   = PositionGetDouble(POSITION_PRICE_OPEN);
      double sl     = PositionGetDouble(POSITION_SL);
      double tp     = PositionGetDouble(POSITION_TP);
      double volume = PositionGetDouble(POSITION_VOLUME);
      datetime opened = (datetime)PositionGetInteger(POSITION_TIME);

      //--- time stop
      if(InpMaxHoldMinutes > 0 &&
         (TimeCurrent() - opened) >= InpMaxHoldMinutes * 60)
      {
         bool closeOK = trade.PositionClose(ticket);
         if(!closeOK || !TradeRetcodeOK())
            PrintFormat("Time-stop close not confirmed (ticket %I64u): retcode=%u (%s)",
                        ticket, trade.ResultRetcode(), trade.ResultRetcodeDescription());
         continue;
      }

      double lock = InpBELockPts * _Point;
      double buf  = atr * InpTrailBufATR;

      if(type == POSITION_TYPE_BUY)
      {
         double newSL = sl;
         bool beDone = (sl >= open);
         bool triggerReached = (bid - open >= atr * InpBEATR);
         bool protectedAtBE = beDone;

         if(triggerReached)
         {
            double be = open + lock;
            if(sl < be) newSL = be;

            //--- swing trail (only after breakeven trigger)
            int idx = iLowest(_Symbol, _Period, MODE_LOW, InpTrailBars, 1);
            if(idx >= 0)
            {
               double swing = iLow(_Symbol, _Period, idx) - buf;
               if(swing > newSL) newSL = swing;
            }
         }

         newSL = NormalizeDouble(newSL, _Digits);
         if(newSL > sl + _Point && newSL < bid - minDist)
         {
            bool modifyOK = trade.PositionModify(ticket, newSL, tp);
            bool modifyConfirmed = modifyOK && TradeRetcodeOK();
            if(!modifyConfirmed)
               PrintFormat("BUY stop modification not confirmed (ticket %I64u): retcode=%u (%s)",
                           ticket, trade.ResultRetcode(), trade.ResultRetcodeDescription());
            else
            {
               protectedAtBE = (newSL >= open);
               if(InpJournal)
                  Journal("STOP_MOVE", "BUY", bid, volume, newSL, tp, 0.0,
                          beDone ? "Trailing stop moved up behind the recent swing low to lock more profit."
                                 : "Price moved 1 ATR in favor: stop moved to breakeven (entry + small lock).");
            }
         }

         //--- only reduce exposure after a breakeven-or-better stop is confirmed
         if(triggerReached && protectedAtBE)
            DoPartialClose(ticket, volume);
      }
      else if(type == POSITION_TYPE_SELL)
      {
         double newSL = sl;
         bool beDone = (sl > 0 && sl <= open);
         bool triggerReached = (open - ask >= atr * InpBEATR);
         bool protectedAtBE = beDone;

         if(triggerReached)
         {
            double be = open - lock;
            if(sl == 0 || sl > be) newSL = be;

            int idx = iHighest(_Symbol, _Period, MODE_HIGH, InpTrailBars, 1);
            if(idx >= 0)
            {
               double swing = iHigh(_Symbol, _Period, idx) + buf;
               if(newSL == 0 || swing < newSL) newSL = swing;
            }
         }

         newSL = NormalizeDouble(newSL, _Digits);
         if(newSL > 0 && (sl == 0 || newSL < sl - _Point) && newSL > ask + minDist)
         {
            bool modifyOK = trade.PositionModify(ticket, newSL, tp);
            bool modifyConfirmed = modifyOK && TradeRetcodeOK();
            if(!modifyConfirmed)
               PrintFormat("SELL stop modification not confirmed (ticket %I64u): retcode=%u (%s)",
                           ticket, trade.ResultRetcode(), trade.ResultRetcodeDescription());
            else
            {
               protectedAtBE = (newSL <= open);
               if(InpJournal)
                  Journal("STOP_MOVE", "SELL", ask, volume, newSL, tp, 0.0,
                          beDone ? "Trailing stop moved down behind the recent swing high to lock more profit."
                                 : "Price moved 1 ATR in favor: stop moved to breakeven (entry - small lock).");
            }
         }

         //--- only reduce exposure after a breakeven-or-better stop is confirmed
         if(triggerReached && protectedAtBE)
            DoPartialClose(ticket, volume);
      }
   }
}

//+------------------------------------------------------------------+
//| If the daily loss limit is hit, close anything still open        |
//+------------------------------------------------------------------+
void EnforceDailyLimit()
{
   if(CountOpenPositions() == 0) return;
   if(!DailyLossHit()) return;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC) != InpMagic) continue;
      bool closeOK = trade.PositionClose(t);
      if(!closeOK || !TradeRetcodeOK())
         PrintFormat("Daily-limit close not confirmed (ticket %I64u): retcode=%u (%s)",
                     t, trade.ResultRetcode(), trade.ResultRetcodeDescription());
   }
}

//+------------------------------------------------------------------+
//| Explain every exit in plain English                              |
//+------------------------------------------------------------------+
void OnTradeTransaction(const MqlTradeTransaction &trans,
                        const MqlTradeRequest &request,
                        const MqlTradeResult &result)
{
   if(trans.type != TRADE_TRANSACTION_DEAL_ADD) return;

   ulong deal = trans.deal;
   if(deal == 0 || !HistoryDealSelect(deal)) return;
   if(HistoryDealGetInteger(deal, DEAL_MAGIC) != InpMagic) return;
   if(HistoryDealGetString(deal, DEAL_SYMBOL) != _Symbol) return;

   long entry = HistoryDealGetInteger(deal, DEAL_ENTRY);
   if(entry != DEAL_ENTRY_OUT && entry != DEAL_ENTRY_INOUT) return;

   double profit = HistoryDealGetDouble(deal, DEAL_PROFIT)
                 + HistoryDealGetDouble(deal, DEAL_SWAP)
                 + HistoryDealGetDouble(deal, DEAL_COMMISSION)
                 + HistoryDealGetDouble(deal, DEAL_FEE);
   double price  = HistoryDealGetDouble(deal, DEAL_PRICE);
   double vol    = HistoryDealGetDouble(deal, DEAL_VOLUME);
   long   reason = HistoryDealGetInteger(deal, DEAL_REASON);
   long   dtype  = HistoryDealGetInteger(deal, DEAL_TYPE);
   ulong  pid    = (ulong)HistoryDealGetInteger(deal, DEAL_POSITION_ID);

   // a SELL deal closes a BUY trade and the other way round
   string side = (dtype == DEAL_TYPE_SELL) ? "BUY" : "SELL";
   bool partial = IsPositionOpen(pid);

   string why;
   string tag;
   if(partial)
   {
      tag = "PARTIAL";
      why = "Partial close: part of the profit was banked at the breakeven trigger. The stop moves to breakeven so the rest of the trade cannot turn into a loss.";
   }
   else if(reason == DEAL_REASON_TP)
   {
      tag = "TP";
      why = StringFormat("Take profit hit: price moved about %.1f ATR in our favor, so the target was reached.", InpTPATR);
   }
   else if(reason == DEAL_REASON_SL)
   {
      if(profit >= 0)
      {
         tag = "TRAIL";
         why = "Stop hit at a protected level: breakeven or the trailing stop locked in the gain before price reversed.";
      }
      else
      {
         tag = "SL";
         why = StringFormat("Stop loss hit: price moved about %.1f ATR against the setup, so the idea was wrong this time. A loss like this is expected; the lot size is what limits the damage.", InpSLATR);
      }
   }
   else if(reason == DEAL_REASON_EXPERT)
   {
      tag = "EA_CLOSE";
      why = "Closed by the EA: the maximum holding time passed or the daily loss limit was reached.";
   }
   else
   {
      tag = "MANUAL";
      why = "Closed manually or by another source.";
   }

   string text = StringFormat("Deal %I64u | position %I64u | reason %d | %s result %.2f. %s",
                              deal, pid, reason, side, profit, why);
   lastDecision = side + " closed at " + DoubleToString(price, _Digits) + " (" + DoubleToString(profit, 2) + "): " + why;

   if(InpJournal)
   {
      Print("=== EXIT === ", text);
      Journal("EXIT_" + tag, side, price, vol, 0.0, 0.0, profit, text);
   }
   MarkExit(price, profit, StringFormat("%s %+.2f", tag, profit));
}

//+------------------------------------------------------------------+
//| On-chart panel: status, the live checklist, last decision        |
//+------------------------------------------------------------------+
void UpdatePanel()
{
   if(!InpShowPanel) return;
   if(InTesterNoVisual()) return;

   static uint lastTick = 0;
   uint nowTick = GetTickCount();
   if(lastTick != 0 && (nowTick - lastTick) < 1000) return;
   lastTick = nowTick;

   datetime lastClose;
   int losses = ConsecutiveLosses(lastClose);
   double mult = RecoveryMultiplier(losses);
   string reason = BlockReason(losses, lastClose);

   Setup s;
   EvaluateSetup(s);

   long spread = SymbolInfoInteger(_Symbol, SYMBOL_SPREAD);
   double pnl = RealizedToday() + FloatingPL();
   string ccy = AccountInfoString(ACCOUNT_CURRENCY);

   string t = "";
   t += "EazyScalper v1.3.3  |  " + _Symbol + "  " + EnumToString(_Period) + "\n";
   t += "STATUS: " + (reason == "" ? "READY" : reason) + "\n";
   t += "Spread " + IntegerToString((int)spread) + " pts (max " + IntegerToString(InpMaxSpreadPts) + ")\n";
   t += "\n";

   if(s.dir > 0)      t += "WHAT THE BOT SEES - looking for BUY (last closed bar)\n";
   else if(s.dir < 0) t += "WHAT THE BOT SEES - looking for SELL (last closed bar)\n";
   else               t += "WHAT THE BOT SEES (last closed bar)\n";
   t += s.lines;
   t += s.pass ? ">> ALL CONDITIONS MET\n" : ">> Waiting: not every condition is met yet\n";
   t += "([OK] pass  [--] fail  [i] info only)\n";
   t += "\n";

   t += "Today P/L " + DoubleToString(pnl, 2) + " " + ccy +
        " (limit -" + DoubleToString(InpMaxDailyLossPct, 1) + "%)\n";
   t += "Loss streak " + IntegerToString(losses) + " | next lot x" + DoubleToString(mult, 2) +
        " | open trades " + IntegerToString(CountOpenPositions()) + "/" + IntegerToString(InpMaxOpenTrades) + "\n";
   t += "\n";
   t += "LAST DECISION: " + lastDecision + "\n";

   Comment(t);
}

//+------------------------------------------------------------------+
void OnTick()
{
   //--- every tick: live management and safety
   if(CountOpenPositions() > 0)
   {
      EnforceDailyLimit();
      ManagePositions();
   }

   UpdatePanel();

   //--- entries only once per new closed bar
   datetime barTime = iTime(_Symbol, _Period, 0);
   if(barTime == lastBarTime) return;
   lastBarTime = barTime;

   CheckEntry();
}
//+------------------------------------------------------------------+
