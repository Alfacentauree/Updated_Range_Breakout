//+------------------------------------------------------------------+
//|                                           RangeBreakout_EA.mq5   |
//|                             Copyright 2026, Advanced Algo Trader |
//|                                             https://www.mql5.com |
//+------------------------------------------------------------------+
#property copyright   "Copyright 2026, Advanced Algo Trader"
#property link        "https://www.mql5.com"
#property version     "1.00"
#property description "Time-Based Daily Range Breakout Expert Advisor for MetaTrader 5"
#property description "Strictly MQL5 with Dynamic Range SL/TP, OCO Logic, and Time-Based Exit"

//--- Include Standard MQL5 Trade Classes (No MT4 code)
#include <Trade\Trade.mqh>
#include <Trade\PositionInfo.mqh>
#include <Trade\OrderInfo.mqh>
#include <Trade\SymbolInfo.mqh>

//+------------------------------------------------------------------+
//| ENUM DEFINITIONS                                                 |
//+------------------------------------------------------------------+
enum ENUM_LOT_SIZE_MODE
{
   LOT_SIZE_FIXED             = 0, // Fixed Lot Size
   LOT_SIZE_PERCENT_BALANCE   = 1, // Percentage of Account Balance (% Risk)
   LOT_SIZE_PERCENT_EQUITY    = 2, // Percentage of Account Equity (% Risk)
   LOT_SIZE_FIXED_RISK_AMOUNT = 3  // Fixed Monetary Risk ($/€ Risk per Trade)
};

//+------------------------------------------------------------------+
//| INPUT PARAMETERS                                                 |
//+------------------------------------------------------------------+

//--- 1. Range Time Settings (Integers for Easy Tester Optimization)
input group "=== 1. Range Time Settings ==="
input int    InpRangeStartHour    = 3;        // Range Start Hour (0 - 23)
input int    InpRangeStartMin     = 0;        // Range Start Minute (0 - 59)
input int    InpRangeEndHour      = 6;        // Range End Hour (0 - 23)
input int    InpRangeEndMin       = 0;        // Range End Minute (0 - 59)
input int    InpCloseAllHour      = 20;       // Close All Hour (0 - 23)
input int    InpCloseAllMin       = 0;        // Close All Minute (0 - 59)
input int    InpEntryToleranceMin = 30;       // Max Mins Past Range End for Entry (0 = unlimited)

//--- 2. Position Sizing & Exit Settings
input group "=== 2. Position Sizing & Exits ==="
input ENUM_LOT_SIZE_MODE InpLotSizeMode = LOT_SIZE_FIXED; // Position Sizing Mode
input double InpFixedLot          = 0.10;     // Fixed Lot Size (if Fixed Lot)
input double InpMaxRangePercent   = 0.0;      // Max Range % Allowed in Fixed Lot Mode (0 = disabled)
input double InpRiskPercent       = 1.0;      // Risk Percentage (% of Balance / Equity)
input double InpRiskAmount        = 50.0;     // Fixed Monetary Risk ($/€ per trade)
input bool   InpSkipIfExceedsRisk = true;     // Skip Trade if Min Lot Exceeds Risk Target
input double InpSLRangeFactor     = 1.0;      // SL Range Factor (SL Dist = Factor * Range)
input double InpTPRangeFactor     = 1.5;      // TP Range Factor (TP Dist = Factor * Range)
input bool   InpWithoutTP         = false;    // Trade Without Take-Profit (Run Open)
input double InpBreakoutBufferPts = 0.0;      // Breakout Buffer in Points (0 = exact range levels)
input double InpMaxSpreadPoints   = 50.0;     // Max Spread Allowed in Points (0 = disabled)

//--- 3. Visuals & Chart Display
input group "=== 3. Visual Settings ==="
input bool   InpDrawVisuals       = true;     // Draw Range & Breakout Levels
input color  InpBoxColor          = clrDodgerBlue; // Range Box / Outline Color
input color  InpBuyColor          = clrMediumSeaGreen; // High / Buy Level Color
input color  InpSellColor         = clrCrimson;    // Low / Sell Level Color
input int    InpLineWidth         = 2;        // Breakout Level Line Width
input bool   InpShowDashboard     = true;     // Show On-Chart HUD Status

//--- 4. EA Execution & Magic Number
input group "=== 4. EA Execution Settings ==="
input bool   InpEnableOCO         = true;     // Enable OCO (true = 1 Side Only, false = Allow Both Sides)
input ulong  InpMagicNumber       = 20260930; // Magic Number
input ulong  InpDeviationPoints   = 10;       // Max Slippage in Points
input string InpTradeComment      = "RBO_MQL5"; // Trade Order Comment

//+------------------------------------------------------------------+
//| GLOBAL OBJECTS & STATE VARIABLES                                 |
//+------------------------------------------------------------------+
CTrade         trade;
CPositionInfo  positionInfo;
COrderInfo     orderInfo;

// Daily / Session Tracking State
datetime g_session_start          = 0;
bool     g_range_calculated       = false;
bool     g_orders_placed_today    = false;
bool     g_buy_order_placed       = false;
bool     g_sell_order_placed      = false;
bool     g_position_opened_today  = false;
bool     g_day_closed_executed    = false;
bool     g_breakout_skipped_today = false;
datetime g_last_visual_update     = 0;
datetime g_last_spread_log        = 0;
string   g_last_dashboard_text    = "";

// Range Values for Current Day
double   g_range_high             = 0.0;
double   g_range_low              = 0.0;
double   g_range_size             = 0.0;
double   g_range_percent          = 0.0;
double   g_calculated_lot         = 0.0;

// Object Name Prefix for Chart Visuals
const string PREFIX = "RBO_";

//+------------------------------------------------------------------+
//| Helper: Configure Broker Filling Mode                            |
//+------------------------------------------------------------------+
void SetProperFillingMode(CTrade &trade_obj, string symbol)
{
   uint filling = (uint)SymbolInfoInteger(symbol, SYMBOL_FILLING_MODE);
   if ((filling & SYMBOL_FILLING_FOK) != 0)
      trade_obj.SetTypeFilling(ORDER_FILLING_FOK);
   else if ((filling & SYMBOL_FILLING_IOC) != 0)
      trade_obj.SetTypeFilling(ORDER_FILLING_IOC);
   else
      trade_obj.SetTypeFilling(ORDER_FILLING_RETURN);
}

//+------------------------------------------------------------------+
//| Helper: Normalize Price to Symbol Digits & Tick Size             |
//+------------------------------------------------------------------+
double NormalizePrice(double price)
{
   double tick_size = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if (tick_size > 0.0)
      return NormalizeDouble(MathRound(price / tick_size) * tick_size, _Digits);
   return NormalizeDouble(price, _Digits);
}

//+------------------------------------------------------------------+
//| Helper: Convert Hours & Minutes of a Base Date into datetime     |
//+------------------------------------------------------------------+
datetime ConstructDateTime(datetime base_time, int hour, int minute)
{
   MqlDateTime dt;
   TimeToStruct(base_time, dt);
   dt.hour = hour;
   dt.min  = minute;
   dt.sec  = 0;
   return StructToTime(dt);
}

//+------------------------------------------------------------------+
//| Helper: Compute Session Window Anchored to a Base Date           |
//+------------------------------------------------------------------+
void ComputeSessionWindow(datetime anchor_time, datetime &start_dt, datetime &end_dt, datetime &close_dt)
{
   start_dt = ConstructDateTime(anchor_time, InpRangeStartHour, InpRangeStartMin);
   end_dt   = ConstructDateTime(anchor_time, InpRangeEndHour, InpRangeEndMin);
   close_dt = ConstructDateTime(anchor_time, InpCloseAllHour, InpCloseAllMin);

   // Handle overnight range window (e.g. 22:00 to 02:00)
   if (end_dt <= start_dt)
   {
      if (anchor_time < end_dt)
         start_dt -= 86400; // Range started yesterday
      else
         end_dt += 86400;   // Range ends tomorrow
   }

   // Handle close time if set past midnight after end time
   if (close_dt <= end_dt)
   {
      close_dt += 86400;
   }
}

//+------------------------------------------------------------------+
//| Calculate Active Start, End, and Close Datetimes                 |
//+------------------------------------------------------------------+
void GetScheduleTimes(datetime current_time, datetime &start_dt, datetime &end_dt, datetime &close_dt)
{
   ComputeSessionWindow(current_time, start_dt, end_dt, close_dt);

   // If before today's range start, check if yesterday's overnight session is still active
   if (current_time < start_dt)
   {
      datetime prev_start, prev_end, prev_close;
      ComputeSessionWindow(current_time - 86400, prev_start, prev_end, prev_close);

      if (current_time < prev_close || (g_session_start == prev_start && !g_day_closed_executed))
      {
         start_dt = prev_start;
         end_dt   = prev_end;
         close_dt = prev_close;
      }
   }
}

//+------------------------------------------------------------------+
//| Calculate Daily Range High and Low over [start_dt, end_dt)       |
//+------------------------------------------------------------------+
bool CalculateRange(datetime start_dt, datetime end_dt, double &high, double &low, bool log_errors = true)
{
   MqlRates rates[];
   ArraySetAsSeries(rates, false);

   // Fetch high-resolution M1 rates for exact minute-level precision
   int copied = CopyRates(_Symbol, PERIOD_M1, start_dt, end_dt, rates);
   if (copied <= 0)
   {
      // Fallback to current chart period if M1 is unavailable
      copied = CopyRates(_Symbol, _Period, start_dt, end_dt, rates);
      if (copied <= 0)
      {
         if (log_errors)
            PrintFormat("Range Breakout: Failed to fetch rates between %s and %s. Error: %d",
                        TimeToString(start_dt), TimeToString(end_dt), GetLastError());
         return false;
      }
   }

   double max_high = -DBL_MAX;
   double min_low  = DBL_MAX;
   int valid_bars = 0;

   for (int i = 0; i < copied; i++)
   {
      // Include only bars opening within the range window [start_dt, end_dt)
      if (rates[i].time >= start_dt && rates[i].time < end_dt)
      {
         if (rates[i].high > max_high) max_high = rates[i].high;
         if (rates[i].low < min_low)   min_low  = rates[i].low;
         valid_bars++;
      }
   }

   if (valid_bars == 0 || max_high <= 0 || min_low >= DBL_MAX || max_high <= min_low)
   {
      if (log_errors)
         PrintFormat("Range Breakout: Insufficient or invalid bars in window [%s - %s]. High: %f, Low: %f",
                     TimeToString(start_dt), TimeToString(end_dt), max_high, min_low);
      return false;
   }

   high = NormalizePrice(max_high);
   low  = NormalizePrice(min_low);
   return true;
}

//+------------------------------------------------------------------+
//| Helper: Get Effective Monetary Risk for Dynamic Position Sizing  |
//+------------------------------------------------------------------+
double GetEffectiveRiskMoney()
{
   if (InpLotSizeMode == LOT_SIZE_PERCENT_BALANCE)
   {
      double balance = AccountInfoDouble(ACCOUNT_BALANCE);
      return balance * (InpRiskPercent / 100.0);
   }
   else if (InpLotSizeMode == LOT_SIZE_PERCENT_EQUITY)
   {
      double equity = AccountInfoDouble(ACCOUNT_EQUITY);
      return equity * (InpRiskPercent / 100.0);
   }
   else if (InpLotSizeMode == LOT_SIZE_FIXED_RISK_AMOUNT)
   {
      return InpRiskAmount;
   }
   return 0.0;
}

//+------------------------------------------------------------------+
//| Helper: Normalize Lot Size to Broker Volume Constraints          |
//+------------------------------------------------------------------+
double NormalizeLots(double raw_lots)
{
   double min_lot  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double max_lot  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double step_lot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if (step_lot <= 0.0) step_lot = 0.01;

   // Quantize down with MathFloor (+epsilon for float precision) to avoid exceeding risk limit
   double lots = MathFloor((raw_lots / step_lot) + 1e-9) * step_lot;

   // Determine decimal digits of volume step
   int lot_digits = 0;
   double s = step_lot;
   while (s < 1.0 && lot_digits < 8)
   {
      s *= 10.0;
      lot_digits++;
   }
   lots = NormalizeDouble(lots, lot_digits);

   // Clamp within broker limits
   if (lots < min_lot)
   {
      if (InpLotSizeMode != LOT_SIZE_FIXED)
         PrintFormat("Range Breakout Warning: Calculated lot (%.4f) is below broker min (%.2f); clamping to %.2f exceeds target risk.",
                     raw_lots, min_lot, min_lot);
      lots = min_lot;
   }
   if (lots > max_lot) lots = max_lot;

   return lots;
}

//+------------------------------------------------------------------+
//| Dynamic Lot Size Calculation based on Fixed or Percent Risk      |
//+------------------------------------------------------------------+
double CalculateRiskLotSize(ENUM_ORDER_TYPE order_type, double entry_price, double sl_price)
{
   double risk_money = GetEffectiveRiskMoney();
   if (risk_money <= 0.0)
      return 0.0;

   double sl_distance = MathAbs(entry_price - sl_price);
   if (sl_distance <= 0.0)
      return 0.0;

   double raw_lots     = 0.0;
   double loss_1_lot   = 0.0;
   double profit_1_lot = 0.0;

   // 1. Primary Method: MT5 native OrderCalcProfit (takes currency conversions & specs into account)
   if (OrderCalcProfit(order_type, _Symbol, 1.0, entry_price, sl_price, profit_1_lot) && profit_1_lot < 0.0)
   {
      loss_1_lot = MathAbs(profit_1_lot);
      if (loss_1_lot > 0.0)
         raw_lots = risk_money / loss_1_lot;
   }
   else
   {
      // 2. Secondary Fallback: Tick Size and Tick Value
      double tick_size = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
      double tick_value = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE_LOSS);
      if (tick_value <= 0.0)
         tick_value = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);

      if (tick_size > 0.0 && tick_value > 0.0)
      {
         double ticks = sl_distance / tick_size;
         loss_1_lot = ticks * tick_value;
         if (loss_1_lot > 0.0)
            raw_lots = risk_money / loss_1_lot;
      }
   }

   if (raw_lots <= 0.0)
   {
      Print("Range Breakout: Unable to calculate lot size from risk parameters.");
      return 0.0;
   }

   double min_lot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   if (InpSkipIfExceedsRisk && min_lot > 0.0 && raw_lots < min_lot)
   {
      PrintFormat("Range Breakout: SL loss at min lot (%.2f) = %.2f exceeds max risk (%.2f). Skipping today's trade.",
                  min_lot, min_lot * loss_1_lot, risk_money);
      return 0.0;
   }

   return NormalizeLots(raw_lots);
}

//+------------------------------------------------------------------+
//| Master Function: Get Lot Size according to Selected Mode         |
//+------------------------------------------------------------------+
double GetLotSize(ENUM_ORDER_TYPE order_type, double entry_price, double sl_price)
{
   if (InpLotSizeMode == LOT_SIZE_FIXED)
   {
      return NormalizeLots(InpFixedLot);
   }
   return CalculateRiskLotSize(order_type, entry_price, sl_price);
}

//+------------------------------------------------------------------+
//| Delete All Remaining Pending Orders with EA Magic Number         |
//+------------------------------------------------------------------+
bool DeleteAllPendingOrders()
{
   bool all_deleted = true;
   for (int i = OrdersTotal() - 1; i >= 0; i--)
   {
      if (orderInfo.SelectByIndex(i))
      {
         if (orderInfo.Symbol() == _Symbol && orderInfo.Magic() == InpMagicNumber)
         {
            ulong ticket = orderInfo.Ticket();
            if (trade.OrderDelete(ticket))
            {
               PrintFormat("Range Breakout: Deleted pending order #%I64u", ticket);
            }
            else
            {
               all_deleted = false;
               PrintFormat("Range Breakout: Failed to delete pending order #%I64u. Error: %u",
                           ticket, trade.ResultRetcode());
            }
         }
      }
   }
   return all_deleted;
}

//+------------------------------------------------------------------+
//| Close All Open Positions with EA Magic Number                    |
//+------------------------------------------------------------------+
bool CloseAllPositions()
{
   bool all_closed = true;
   for (int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if (positionInfo.SelectByIndex(i))
      {
         if (positionInfo.Symbol() == _Symbol && positionInfo.Magic() == InpMagicNumber)
         {
            ulong ticket = positionInfo.Ticket();
            if (trade.PositionClose(ticket))
            {
               PrintFormat("Range Breakout: Closed position #%I64u", ticket);
            }
            else
            {
               all_closed = false;
               PrintFormat("Range Breakout: Failed to close position #%I64u. Error: %u",
                           ticket, trade.ResultRetcode());
            }
         }
      }
   }
   return all_closed;
}

//+------------------------------------------------------------------+
//| Helper: Scan Current EA Positions and Pending Orders             |
//+------------------------------------------------------------------+
void ScanEAExposure(int &pos_count, bool &has_buy_order, bool &has_sell_order, int &pending_count)
{
   pos_count      = 0;
   has_buy_order  = false;
   has_sell_order = false;
   pending_count  = 0;

   for (int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if (positionInfo.SelectByIndex(i))
      {
         if (positionInfo.Symbol() == _Symbol && positionInfo.Magic() == InpMagicNumber)
            pos_count++;
      }
   }

   for (int i = OrdersTotal() - 1; i >= 0; i--)
   {
      if (orderInfo.SelectByIndex(i))
      {
         if (orderInfo.Symbol() == _Symbol && orderInfo.Magic() == InpMagicNumber)
         {
            pending_count++;
            ENUM_ORDER_TYPE otype = orderInfo.OrderType();
            if (otype == ORDER_TYPE_BUY_STOP || otype == ORDER_TYPE_BUY_LIMIT || otype == ORDER_TYPE_BUY_STOP_LIMIT)
               has_buy_order = true;
            else if (otype == ORDER_TYPE_SELL_STOP || otype == ORDER_TYPE_SELL_LIMIT || otype == ORDER_TYPE_SELL_STOP_LIMIT)
               has_sell_order = true;
         }
      }
   }
}

//+------------------------------------------------------------------+
//| Chart Visuals: Draw Daily Range Box and Breakout Lines           |
//+------------------------------------------------------------------+
void DrawRangeVisuals(datetime start_dt, datetime end_dt, datetime close_dt, double high, double low)
{
   if (!InpDrawVisuals) return;

   string day_str = TimeToString(start_dt, TIME_DATE);
   string box_name  = PREFIX + "Box_"  + day_str;
   string high_name = PREFIX + "High_" + day_str;
   string low_name  = PREFIX + "Low_"  + day_str;
   string lbl_high  = PREFIX + "LblH_" + day_str;
   string lbl_low   = PREFIX + "LblL_" + day_str;

   // 1. Range Rectangle Box
   if (ObjectFind(0, box_name) < 0)
      ObjectCreate(0, box_name, OBJ_RECTANGLE, 0, start_dt, high, end_dt, low);
   else
   {
      ObjectMove(0, box_name, 0, start_dt, high);
      ObjectMove(0, box_name, 1, end_dt, low);
   }
   ObjectSetInteger(0, box_name, OBJPROP_COLOR, InpBoxColor);
   ObjectSetInteger(0, box_name, OBJPROP_STYLE, STYLE_SOLID);
   ObjectSetInteger(0, box_name, OBJPROP_WIDTH, 1);
   ObjectSetInteger(0, box_name, OBJPROP_BACK, true);
   ObjectSetInteger(0, box_name, OBJPROP_FILL, true);
   ObjectSetInteger(0, box_name, OBJPROP_SELECTABLE, false);

   // 2. High Line (Buy Stop breakout level extended to Close All time)
   double buf_dist   = InpBreakoutBufferPts * _Point;
   double buy_level  = NormalizePrice(high + buf_dist);
   double sell_level = NormalizePrice(low - buf_dist);

   if (ObjectFind(0, high_name) < 0)
      ObjectCreate(0, high_name, OBJ_TREND, 0, start_dt, buy_level, close_dt, buy_level);
   else
   {
      ObjectMove(0, high_name, 0, start_dt, buy_level);
      ObjectMove(0, high_name, 1, close_dt, buy_level);
   }
   ObjectSetInteger(0, high_name, OBJPROP_COLOR, InpBuyColor);
   ObjectSetInteger(0, high_name, OBJPROP_STYLE, STYLE_SOLID);
   ObjectSetInteger(0, high_name, OBJPROP_WIDTH, InpLineWidth);
   ObjectSetInteger(0, high_name, OBJPROP_RAY_RIGHT, false);
   ObjectSetInteger(0, high_name, OBJPROP_SELECTABLE, false);

   // 3. Low Line (Sell Stop breakout level extended to Close All time)
   if (ObjectFind(0, low_name) < 0)
      ObjectCreate(0, low_name, OBJ_TREND, 0, start_dt, sell_level, close_dt, sell_level);
   else
   {
      ObjectMove(0, low_name, 0, start_dt, sell_level);
      ObjectMove(0, low_name, 1, close_dt, sell_level);
   }
   ObjectSetInteger(0, low_name, OBJPROP_COLOR, InpSellColor);
   ObjectSetInteger(0, low_name, OBJPROP_STYLE, STYLE_SOLID);
   ObjectSetInteger(0, low_name, OBJPROP_WIDTH, InpLineWidth);
   ObjectSetInteger(0, low_name, OBJPROP_RAY_RIGHT, false);
   ObjectSetInteger(0, low_name, OBJPROP_SELECTABLE, false);

   // 4. Text Labels
   double points = (high - low) / _Point;
   double pct = (low > 0.0) ? ((high - low) / low * 100.0) : 0.0;
   string text_h = StringFormat(" Range High: %.*f | Buy Level: %.*f", _Digits, high, _Digits, buy_level);
   string text_l = StringFormat(" Range Low: %.*f | Sell Level: %.*f | Size: %.1f pts (%.2f%%)", _Digits, low, _Digits, sell_level, points, pct);

   if (ObjectFind(0, lbl_high) < 0)
      ObjectCreate(0, lbl_high, OBJ_TEXT, 0, end_dt, buy_level);
   else
      ObjectMove(0, lbl_high, 0, end_dt, buy_level);
   ObjectSetString(0, lbl_high, OBJPROP_TEXT, text_h);
   ObjectSetInteger(0, lbl_high, OBJPROP_COLOR, InpBuyColor);
   ObjectSetInteger(0, lbl_high, OBJPROP_FONTSIZE, 9);
   ObjectSetInteger(0, lbl_high, OBJPROP_ANCHOR, ANCHOR_LEFT_LOWER);

   if (ObjectFind(0, lbl_low) < 0)
      ObjectCreate(0, lbl_low, OBJ_TEXT, 0, end_dt, sell_level);
   else
      ObjectMove(0, lbl_low, 0, end_dt, sell_level);
   ObjectSetString(0, lbl_low, OBJPROP_TEXT, text_l);
   ObjectSetInteger(0, lbl_low, OBJPROP_COLOR, InpSellColor);
   ObjectSetInteger(0, lbl_low, OBJPROP_FONTSIZE, 9);
   ObjectSetInteger(0, lbl_low, OBJPROP_ANCHOR, ANCHOR_LEFT_UPPER);

   ChartRedraw(0);
}

//+------------------------------------------------------------------+
//| Remove All Visual Objects Created by the EA                      |
//+------------------------------------------------------------------+
void CleanUpVisuals()
{
   ObjectsDeleteAll(0, PREFIX);
   Comment("");
   ChartRedraw(0);
}

//+------------------------------------------------------------------+
//| On-Chart HUD Status Dashboard                                    |
//+------------------------------------------------------------------+
void UpdateDashboard(datetime now, datetime start_dt, datetime end_dt, datetime close_dt)
{
   if (!InpShowDashboard) return;

   string status_str = "Waiting for Range Start";
   if (now >= close_dt || g_day_closed_executed)
      status_str = "Day Closed (Done until tomorrow)";
   else if (g_breakout_skipped_today)
      status_str = "Breakout Skipped (Range / Risk Filter)";
   else if (g_position_opened_today)
      status_str = "Position Active (Trade In Progress)";
   else if (g_orders_placed_today)
      status_str = InpEnableOCO ? "Pending Orders Active (Monitoring OCO)" : "Pending Orders Active (Both Sides)";
   else if (now >= end_dt)
      status_str = "Evaluating Breakout";
   else if (now >= start_dt)
      status_str = "Range Window Forming...";

   int open_pos_count = 0, pending_order_count = 0;
   bool has_buy = false, has_sell = false;
   ScanEAExposure(open_pos_count, has_buy, has_sell, pending_order_count);

   string tp_str = InpWithoutTP ? "None (Open Runner)" : StringFormat("%.2fx Range (%.1f pts)", InpTPRangeFactor, (g_range_size * InpTPRangeFactor) / _Point);
   string sl_str = StringFormat("%.2fx Range (%.1f pts)", InpSLRangeFactor, (g_range_size * InpSLRangeFactor) / _Point);

   string lot_mode_str = "";
   if (InpLotSizeMode == LOT_SIZE_FIXED)
      lot_mode_str = StringFormat("Fixed (%.2f lots)", InpFixedLot);
   else if (InpLotSizeMode == LOT_SIZE_PERCENT_BALANCE)
      lot_mode_str = StringFormat("Balance %.2f%%%s", InpRiskPercent, (g_calculated_lot > 0.0) ? StringFormat(" (%.2f lots)", g_calculated_lot) : "");
   else if (InpLotSizeMode == LOT_SIZE_PERCENT_EQUITY)
      lot_mode_str = StringFormat("Equity %.2f%%%s", InpRiskPercent, (g_calculated_lot > 0.0) ? StringFormat(" (%.2f lots)", g_calculated_lot) : "");
   else if (InpLotSizeMode == LOT_SIZE_FIXED_RISK_AMOUNT)
      lot_mode_str = StringFormat("Fixed Risk $%.2f%s", InpRiskAmount, (g_calculated_lot > 0.0) ? StringFormat(" (%.2f lots)", g_calculated_lot) : "");

   string text = "";
   text += "========================================================\n";
   text += "       TIME-BASED RANGE BREAKOUT EA (MQL5)              \n";
   text += "========================================================\n";
   text += StringFormat("  Server Time:      %s\n", TimeToString(now, TIME_DATE | TIME_SECONDS));
   text += StringFormat("  Range Window:     %02d:%02d -> %02d:%02d\n", InpRangeStartHour, InpRangeStartMin, InpRangeEndHour, InpRangeEndMin);
   text += StringFormat("  Close All Time:   %02d:%02d\n", InpCloseAllHour, InpCloseAllMin);
   text += StringFormat("  Current Phase:    %s\n", status_str);
   text += "--------------------------------------------------------\n";
   if (g_range_calculated)
   {
      text += StringFormat("  Range High:       %.*f\n", _Digits, g_range_high);
      text += StringFormat("  Range Low:        %.*f\n", _Digits, g_range_low);
      text += StringFormat("  Range Size:       %.1f points (%.*f) [%.2f%%]\n", g_range_size / _Point, _Digits, g_range_size, g_range_percent);
      text += StringFormat("  Stop Loss:        %s\n", sl_str);
      text += StringFormat("  Take Profit:      %s\n", tp_str);
      text += StringFormat("  Position Size:    %s\n", lot_mode_str);
   }
   else
   {
      text += "  Range Info:       [Awaiting Range End Time]\n";
      text += StringFormat("  Position Size:    %s\n", lot_mode_str);
   }
   text += "--------------------------------------------------------\n";
   text += StringFormat("  Execution Mode:   %s\n", InpEnableOCO ? "OCO (1 Side Only)" : "Both Sides Allowed (No Cancel)");
   text += StringFormat("  Open Positions:   %d  |  Pending Orders: %d\n", open_pos_count, pending_order_count);
   string traded_str = "No";
   if (g_breakout_skipped_today)
      traded_str = "Skipped (Filtered)";
   else if (g_orders_placed_today)
      traded_str = InpEnableOCO ? "Yes (1 Trade / Day)" : "Yes (Both Sides Active)";

   text += StringFormat("  Traded Today:     %s  |  Day Finished: %s\n",
                        traded_str,
                        g_day_closed_executed ? "Yes" : "No");
   text += "========================================================";

   if (text != g_last_dashboard_text)
   {
      g_last_dashboard_text = text;
      Comment(text);
   }
}

//+------------------------------------------------------------------+
//| Check and Execute Entry at Range End Time                        |
//+------------------------------------------------------------------+
void ProcessRangeEndEntry(datetime start_dt, datetime end_dt, datetime close_dt)
{
   // Safety guard: never place duplicate orders if exposure already exists
   int pos_count = 0, pending_count = 0;
   bool has_buy_order = false, has_sell_order = false;
   ScanEAExposure(pos_count, has_buy_order, has_sell_order, pending_count);
   if (pos_count > 0)
   {
      g_position_opened_today = true;
      g_orders_placed_today   = true;
      if (InpEnableOCO && pending_count > 0)
         DeleteAllPendingOrders();
      return;
   }
   if (has_buy_order)  g_buy_order_placed  = true;
   if (has_sell_order) g_sell_order_placed = true;
   if (g_buy_order_placed && g_sell_order_placed)
   {
      g_orders_placed_today = true;
      return;
   }

   // Check entry tolerance limit
   if (InpEntryToleranceMin > 0)
   {
      datetime max_entry_time = end_dt + (InpEntryToleranceMin * 60);
      if (TimeCurrent() > max_entry_time)
      {
         if (!g_buy_order_placed && !g_sell_order_placed)
         {
            PrintFormat("Range Breakout: Range End was more than %d minutes ago. Skipping today's entry.", InpEntryToleranceMin);
            g_breakout_skipped_today = true;
         }
         g_orders_placed_today = true;
         return;
      }
   }

   // Check spread filter
   MqlTick tick;
   if (!SymbolInfoTick(_Symbol, tick))
   {
      Print("Range Breakout: Failed to get current tick.");
      return;
   }

   double current_spread = (tick.ask - tick.bid) / _Point;
   if (InpMaxSpreadPoints > 0.0 && current_spread > InpMaxSpreadPoints)
   {
      if (TimeCurrent() - g_last_spread_log >= 10)
      {
         g_last_spread_log = TimeCurrent();
         PrintFormat("Range Breakout: Spread too high (%.1f points > max %.1f). Waiting...",
                     current_spread, InpMaxSpreadPoints);
      }
      return;
   }

   // Calculate today's range (if not already computed in this session)
   if (!g_range_calculated)
   {
      if (!CalculateRange(start_dt, end_dt, g_range_high, g_range_low))
      {
         Print("Range Breakout: Range calculation failed. Entry aborted.");
         return;
      }

      g_range_size = g_range_high - g_range_low;
      g_range_percent = (g_range_low > 0.0) ? ((g_range_size / g_range_low) * 100.0) : 0.0;
      g_range_calculated = true;

      // Draw chart visuals
      DrawRangeVisuals(start_dt, end_dt, close_dt, g_range_high, g_range_low);
   }

   // Fixed Lot mode: skip today's trade if range percentage exceeds allowed maximum
   if (InpLotSizeMode == LOT_SIZE_FIXED && InpMaxRangePercent > 0.0 && g_range_percent > InpMaxRangePercent)
   {
      PrintFormat("Range Breakout: Range size (%.2f%%) exceeds Max Range (%.2f%%) in Fixed Lot mode. Skipping today's trade.",
                  g_range_percent, InpMaxRangePercent);
      g_breakout_skipped_today = true;
      g_orders_placed_today    = true;
      return;
   }

   // Dynamic SL and TP distances based on range size
   double sl_dist = g_range_size * InpSLRangeFactor;
   double tp_dist = InpWithoutTP ? 0.0 : (g_range_size * InpTPRangeFactor);

   // Minimum broker stop level distance
   int stop_level = (int)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   double min_stop_dist = stop_level * _Point;

   // Validate SL and TP distances against broker stop level
   if (min_stop_dist > 0.0 && (sl_dist < min_stop_dist || (!InpWithoutTP && tp_dist < min_stop_dist)))
   {
      PrintFormat("Range Breakout: SL (%.1f pts) or TP (%.1f pts) is below broker min stop level (%.1f pts). Skipping today's trade.",
                  sl_dist / _Point, tp_dist / _Point, min_stop_dist / _Point);
      g_breakout_skipped_today = true;
      g_orders_placed_today    = true;
      return;
   }

   // Calculate breakout entry levels (with optional buffer outside range boundaries)
   double buffer_dist = InpBreakoutBufferPts * _Point;
   double buy_entry   = NormalizePrice(g_range_high + buffer_dist);
   double sell_entry  = NormalizePrice(g_range_low - buffer_dist);

   // If price has already reached or broken out beyond the entry level (only check before any order is placed)
   if (!g_buy_order_placed && !g_sell_order_placed)
   {
      if (tick.ask >= buy_entry - min_stop_dist)
      {
         PrintFormat("Range Breakout: Price (Ask: %.*f) has already reached or is within stop level of Buy Entry (%.*f) at Range End. Skipping today's trade.",
                     _Digits, tick.ask, _Digits, buy_entry);
         g_breakout_skipped_today = true;
         g_orders_placed_today    = true;
         return;
      }
      if (tick.bid <= sell_entry + min_stop_dist)
      {
         PrintFormat("Range Breakout: Price (Bid: %.*f) has already reached or is within stop level of Sell Entry (%.*f) at Range End. Skipping today's trade.",
                     _Digits, tick.bid, _Digits, sell_entry);
         g_breakout_skipped_today = true;
         g_orders_placed_today    = true;
         return;
      }
   }

   // Place Pending Orders at buffered levels, while keeping SL anchored to the range boundaries
   double buy_sl     = NormalizePrice(g_range_high - sl_dist);
   double buy_tp     = InpWithoutTP ? 0.0 : NormalizePrice(buy_entry + tp_dist);

   double sell_sl    = NormalizePrice(g_range_low + sl_dist);
   double sell_tp    = InpWithoutTP ? 0.0 : NormalizePrice(sell_entry - tp_dist);

   double buy_lots  = GetLotSize(ORDER_TYPE_BUY, buy_entry, buy_sl);
   double sell_lots = GetLotSize(ORDER_TYPE_SELL, sell_entry, sell_sl);
   if (buy_lots <= 0.0 || sell_lots <= 0.0)
   {
      Print("Range Breakout: Lot size is 0 (risk limit or calculation failure). Skipping today's trade.");
      g_breakout_skipped_today = true;
      g_orders_placed_today    = true;
      return;
   }
   g_calculated_lot = buy_lots;

   if (!g_buy_order_placed)
   {
      if (trade.BuyStop(buy_lots, buy_entry, _Symbol, buy_sl, buy_tp, ORDER_TIME_GTC, 0, InpTradeComment))
      {
         g_buy_order_placed = true;
         PrintFormat("Range Breakout: Placed Buy Stop #%I64u @ Range High %.*f | SL: %.*f | TP: %.*f | Lots: %.2f",
                     trade.ResultOrder(), _Digits, buy_entry, _Digits, buy_sl, _Digits, buy_tp, buy_lots);
      }
      else
      {
         PrintFormat("Range Breakout: Failed to place Buy Stop. Retcode: %u", trade.ResultRetcode());
      }
   }

   if (!g_sell_order_placed)
   {
      if (trade.SellStop(sell_lots, sell_entry, _Symbol, sell_sl, sell_tp, ORDER_TIME_GTC, 0, InpTradeComment))
      {
         g_sell_order_placed = true;
         PrintFormat("Range Breakout: Placed Sell Stop #%I64u @ Range Low %.*f | SL: %.*f | TP: %.*f | Lots: %.2f",
                     trade.ResultOrder(), _Digits, sell_entry, _Digits, sell_sl, _Digits, sell_tp, sell_lots);
      }
      else
      {
         PrintFormat("Range Breakout: Failed to place Sell Stop. Retcode: %u", trade.ResultRetcode());
      }
   }

   if (g_buy_order_placed && g_sell_order_placed)
   {
      g_orders_placed_today = true;
   }
}

//+------------------------------------------------------------------+
//| Check and Execute OCO Safety Sweep                               |
//+------------------------------------------------------------------+
void CheckOCOCondition()
{
   if (!InpEnableOCO) return;
   if (!g_orders_placed_today || g_day_closed_executed) return;

   int pos_count = 0, pending_count = 0;
   bool has_buy = false, has_sell = false;
   ScanEAExposure(pos_count, has_buy, has_sell, pending_count);

   if (pos_count > 0)
      g_position_opened_today = true;

   // If a position exists (or opened earlier today), delete any remaining pending orders (OCO rule)
   if (g_position_opened_today && pending_count > 0)
   {
      DeleteAllPendingOrders();
   }
}

//+------------------------------------------------------------------+
//| Expert initialization function                                   |
//+------------------------------------------------------------------+
int OnInit()
{
   // Validate Parameter Inputs
   if (InpRangeStartHour < 0 || InpRangeStartHour > 23 ||
       InpRangeEndHour < 0   || InpRangeEndHour > 23   ||
       InpCloseAllHour < 0   || InpCloseAllHour > 23)
   {
      Print("Init Error: Hour parameters must be between 0 and 23.");
      return INIT_PARAMETERS_INCORRECT;
   }

   if (InpRangeStartMin < 0 || InpRangeStartMin > 59 ||
       InpRangeEndMin < 0   || InpRangeEndMin > 59   ||
       InpCloseAllMin < 0   || InpCloseAllMin > 59)
   {
      Print("Init Error: Minute parameters must be between 0 and 59.");
      return INIT_PARAMETERS_INCORRECT;
   }

   if (InpRangeStartHour == InpRangeEndHour && InpRangeStartMin == InpRangeEndMin)
   {
      Print("Init Error: Range Start Time cannot be equal to Range End Time.");
      return INIT_PARAMETERS_INCORRECT;
   }

   if (InpLotSizeMode == LOT_SIZE_FIXED)
   {
      if (InpFixedLot <= 0.0)
      {
         Print("Init Error: Fixed Lot Size must be greater than 0.");
         return INIT_PARAMETERS_INCORRECT;
      }

      if (InpMaxRangePercent < 0.0)
      {
         Print("Init Error: Max Range Percentage cannot be negative.");
         return INIT_PARAMETERS_INCORRECT;
      }

      double min_lot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
      double max_lot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
      if (min_lot > 0.0 && InpFixedLot < min_lot)
      {
         PrintFormat("Init Warning: Fixed Lot (%.2f) is below symbol minimum (%.2f). It will be clamped to minimum.", InpFixedLot, min_lot);
      }
      if (max_lot > 0.0 && InpFixedLot > max_lot)
      {
         PrintFormat("Init Warning: Fixed Lot (%.2f) is above symbol maximum (%.2f). It will be clamped to maximum.", InpFixedLot, max_lot);
      }
   }
   else if (InpLotSizeMode == LOT_SIZE_PERCENT_BALANCE || InpLotSizeMode == LOT_SIZE_PERCENT_EQUITY)
   {
      if (InpRiskPercent <= 0.0)
      {
         Print("Init Error: Risk Percentage must be greater than 0.");
         return INIT_PARAMETERS_INCORRECT;
      }
   }
   else if (InpLotSizeMode == LOT_SIZE_FIXED_RISK_AMOUNT)
   {
      if (InpRiskAmount <= 0.0)
      {
         Print("Init Error: Fixed Risk Amount must be greater than 0.");
         return INIT_PARAMETERS_INCORRECT;
      }
   }

   if (InpSLRangeFactor <= 0.0)
   {
      Print("Init Error: SL Range Factor must be greater than 0.");
      return INIT_PARAMETERS_INCORRECT;
   }

   if (!InpWithoutTP && InpTPRangeFactor <= 0.0)
   {
      Print("Init Error: TP Range Factor must be greater than 0 when Without TP is false.");
      return INIT_PARAMETERS_INCORRECT;
   }

   if (InpBreakoutBufferPts < 0.0)
   {
      Print("Init Error: Breakout Buffer Points cannot be negative.");
      return INIT_PARAMETERS_INCORRECT;
   }

   // Initialize CTrade Settings
   trade.SetExpertMagicNumber(InpMagicNumber);
   trade.SetDeviationInPoints(InpDeviationPoints);
   SetProperFillingMode(trade, _Symbol);

   // Recover active session state if EA is attached/restarted mid-day
   datetime now = TimeCurrent();
   if (now > 0)
   {
      datetime start_dt, end_dt, close_dt;
      GetScheduleTimes(now, start_dt, end_dt, close_dt);
      g_session_start = start_dt;

      int pos_count = 0, pending_count = 0;
      bool has_buy = false, has_sell = false;
      ScanEAExposure(pos_count, has_buy, has_sell, pending_count);

      if (pos_count > 0 || pending_count > 0)
      {
         g_buy_order_placed      = has_buy;
         g_sell_order_placed     = has_sell;
         g_position_opened_today = (pos_count > 0);
         g_orders_placed_today   = (pos_count > 0 || (has_buy && has_sell));

         if (now >= end_dt && CalculateRange(start_dt, end_dt, g_range_high, g_range_low, false))
         {
            g_range_size       = g_range_high - g_range_low;
            g_range_percent    = (g_range_low > 0.0) ? ((g_range_size / g_range_low) * 100.0) : 0.0;
            g_range_calculated = true;
            DrawRangeVisuals(start_dt, end_dt, close_dt, g_range_high, g_range_low);
         }

         PrintFormat("Range Breakout: Recovered mid-session state (Positions: %d, Pending: %d).",
                     pos_count, pending_count);
      }
   }

   string mode_str = "Fixed Lot";
   if (InpLotSizeMode == LOT_SIZE_PERCENT_BALANCE) mode_str = StringFormat("Balance %.2f%%", InpRiskPercent);
   else if (InpLotSizeMode == LOT_SIZE_PERCENT_EQUITY) mode_str = StringFormat("Equity %.2f%%", InpRiskPercent);
   else if (InpLotSizeMode == LOT_SIZE_FIXED_RISK_AMOUNT) mode_str = StringFormat("Fixed Risk $%.2f", InpRiskAmount);

   PrintFormat("Range Breakout EA initialized on %s. Magic: %I64u, Pos Size Mode: %s, SL Factor: %.2f, TP Factor: %.2f, OCO: %s",
               _Symbol, InpMagicNumber, mode_str, InpSLRangeFactor, InpTPRangeFactor, InpEnableOCO ? "Enabled" : "Disabled (Both Sides Allowed)");

   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
//| Expert deinitialization function                                 |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   CleanUpVisuals();
   PrintFormat("Range Breakout EA deinitialized. Reason code: %d", reason);
}

//+------------------------------------------------------------------+
//| Expert Trade Transaction Event Handler (Fast Event-Driven OCO)   |
//+------------------------------------------------------------------+
void OnTradeTransaction(const MqlTradeTransaction &trans,
                        const MqlTradeRequest &request,
                        const MqlTradeResult &result)
{
   // Listen for Deal Add events to execute OCO instantly upon order execution
   if (trans.type == TRADE_TRANSACTION_DEAL_ADD)
   {
      if (HistoryDealSelect(trans.deal))
      {
         string deal_symbol = HistoryDealGetString(trans.deal, DEAL_SYMBOL);
         ulong  deal_magic  = (ulong)HistoryDealGetInteger(trans.deal, DEAL_MAGIC);
         ENUM_DEAL_ENTRY entry = (ENUM_DEAL_ENTRY)HistoryDealGetInteger(trans.deal, DEAL_ENTRY);

         if (deal_symbol == _Symbol && deal_magic == InpMagicNumber && entry == DEAL_ENTRY_IN)
         {
            g_position_opened_today = true;
            if (InpEnableOCO)
            {
               PrintFormat("OCO Event: Entry Deal #%I64u confirmed. Immediately deleting opposite pending order.", trans.deal);
               DeleteAllPendingOrders();
            }
            else
            {
               PrintFormat("Entry Deal #%I64u confirmed. Both Sides Mode: Keeping opposite pending order active.", trans.deal);
            }
         }
      }
   }
}

//+------------------------------------------------------------------+
//| Expert tick function (Runtime Efficient Execution)               |
//+------------------------------------------------------------------+
void OnTick()
{
   datetime now = TimeCurrent();

   // 1. Schedule Times for Active Session (handles overnight ranges & overnight close times)
   datetime start_dt, end_dt, close_dt;
   GetScheduleTimes(now, start_dt, end_dt, close_dt);

   // 2. Session Rollover: Reset daily state only when a new session begins
   if (start_dt != g_session_start)
   {
      g_session_start          = start_dt;
      g_range_calculated       = false;
      g_orders_placed_today    = false;
      g_buy_order_placed       = false;
      g_sell_order_placed      = false;
      g_position_opened_today  = false;
      g_day_closed_executed    = false;
      g_breakout_skipped_today = false;
      g_range_high             = 0.0;
      g_range_low              = 0.0;
      g_range_size             = 0.0;
      g_range_percent          = 0.0;
      g_calculated_lot         = 0.0;
      g_last_visual_update     = 0;
      g_last_spread_log        = 0;
   }

   // 3. Fast Exit: If Close All Time reached for active session
   if (now >= close_dt)
   {
      if (!g_day_closed_executed)
      {
         PrintFormat("Close All Time reached (%s). Forcefully closing all positions and pending orders.",
                     TimeToString(now));
         bool closed_ok  = CloseAllPositions();
         bool deleted_ok = DeleteAllPendingOrders();
         if (closed_ok && deleted_ok)
            g_day_closed_executed = true;
      }
      UpdateDashboard(now, start_dt, end_dt, close_dt);
      return; // Fast return: No new trades allowed until next session's range
   }

   // 4. Fast Exit: If current time is prior to range start
   if (now < start_dt)
   {
      UpdateDashboard(now, start_dt, end_dt, close_dt);
      return; // Waiting for range to begin
   }

   // 5. Forming Window: Range is currently being formed [start_dt, end_dt)
   if (now < end_dt)
   {
      // Real-time visual update during range formation (throttled to max 1/sec)
      if (InpDrawVisuals && now > g_last_visual_update)
      {
         g_last_visual_update = now;
         double cur_h, cur_l;
         if (CalculateRange(start_dt, now, cur_h, cur_l, false))
         {
            if (!g_range_calculated || cur_h != g_range_high || cur_l != g_range_low)
            {
               g_range_high = cur_h;
               g_range_low  = cur_l;
               g_range_size = cur_h - cur_l;
               g_range_percent = (cur_l > 0.0) ? ((g_range_size / cur_l) * 100.0) : 0.0;
               g_range_calculated = true;
               DrawRangeVisuals(start_dt, end_dt, close_dt, cur_h, cur_l);
            }
         }
      }
      UpdateDashboard(now, start_dt, end_dt, close_dt);
      return;
   }

   // 6. Range End reached [end_dt <= now < close_dt]
   // Check OCO logic if orders were already placed
   if (g_orders_placed_today)
   {
      if (InpEnableOCO)
         CheckOCOCondition();
      UpdateDashboard(now, start_dt, end_dt, close_dt);
      return; // Trade for today already managed. Exit early!
   }

   // 7. Place Breakout Orders (Pending or Market)
   ProcessRangeEndEntry(start_dt, end_dt, close_dt);

   // Update HUD Dashboard
   UpdateDashboard(now, start_dt, end_dt, close_dt);
}
//+------------------------------------------------------------------+
