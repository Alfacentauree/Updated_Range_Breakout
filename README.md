# Time-Based Daily Range Breakout EA (MetaTrader 5)

An Expert Advisor for **MetaTrader 5** written exclusively in **pure MQL5** (with zero MT4 legacy code). It implements a **Time-Based Daily Range Breakout** strategy with dynamic range-based Stop-Loss (SL) and Take-Profit (TP), flexible position sizing (Fixed Lot or Equity/Balance Risk Percentage), One-Cancels-Other (OCO) order execution, and end-of-day time exits.

---

## 🌟 Key Features

1. **Precision Time-Window Range Calculation**
   - User inputs for **Range Start Time** and **Range End Time** using integer hours and minutes (0–23 and 0–59) for straightforward step-optimization in the MT5 Strategy Tester.
   - Accurately identifies the highest high and lowest low formed during this exact window every trading day.
   - High-resolution M1 data is utilized to guarantee minute-level precision regardless of which chart timeframe the EA is attached to.

2. **Smart Breakout & Entry Management**
   - **Strict Range Boundary Execution**: Places a **Buy Stop** exactly at the Range High and a **Sell Stop** exactly at the Range Low right when Range End Time arrives.
   - **No Market Chasing**: If the price has already reached or broken out beyond the Range High or Low at Range End Time, the EA safely skips trading for the day rather than chasing the price with a drifted market entry.
   - **Strict 1 Trade Per Day Rule**: Enforces only one trade direction per calendar day.

3. **One-Cancels-Other (OCO) vs. Both Sides Mode**
   - **OCO Mode (`InpEnableOCO = true`)**: Dual-layer OCO architecture ensures only one breakout side is traded per day. When one side executes, the opposing pending order is instantly cancelled.
   - **Both Sides Mode (`InpEnableOCO = false`)**: Allows both Buy and Sell breakout orders to remain active in the same session. If Buy triggers, Sell Stop remains intact, allowing traders to capture market reversals or two-way daily expansion without deleting orders.

4. **Flexible Position Sizing (Fixed Lot & Equity / Balance % Risk)**
   - Supports 4 position sizing modes via `InpLotSizeMode`:
     - **Fixed Lot Size (`LOT_SIZE_FIXED`)**: Explicit volume control via `InpFixedLot` (e.g. 0.10 lots).
     - **Balance Percentage (`LOT_SIZE_PERCENT_BALANCE`)**: Dynamically sizes trades to risk a specified % of account balance (`InpRiskPercent`) based on the SL distance.
     - **Equity Percentage (`LOT_SIZE_PERCENT_EQUITY`)**: Dynamically sizes trades to risk a specified % of live account equity (`InpRiskPercent`) based on the SL distance.
     - **Fixed Monetary Risk (`LOT_SIZE_FIXED_RISK_AMOUNT`)**: Direct cash risk per trade (`InpRiskAmount`).
   - Automatically conforms to broker lot constraints: `SYMBOL_VOLUME_MIN`, `SYMBOL_VOLUME_MAX`, and `SYMBOL_VOLUME_STEP`.
   - Uses `MathFloor` quantization and clamping to ensure exact broker compliance.

5. **Dynamic Range Factors for SL and TP**
   - Does not use static pips. Stop Loss and Take Profit distances adapt dynamically each day to market volatility based on the calculated range size ($High - Low$):
     $$\text{SL Distance} = \text{Range Size} \times \text{SL Range Factor}$$
     $$\text{TP Distance} = \text{Range Size} \times \text{TP Range Factor}$$
   - Includes a **Without Take-Profit** toggle (`InpWithoutTP`) to allow trades to run open until hit by Stop-Loss or closed by the Time Exit.

6. **End-of-Day Time Exit**
   - Forcefully closes any open position and purges all active pending orders at the designated **Close All Time** (e.g., 20:00).
   - Locks trading until the next day's range window begins.

7. **Visual Chart Display & HUD Dashboard**
   - Draws a semi-transparent shaded range box covering $[Start, End]$ and extends breakout levels to the Close All Time.
   - Displays a clean real-time status dashboard directly on the chart with live metrics (Range High/Low/Size, position sizing mode, open orders, current phase).
   - Automatically cleans up all chart objects upon deinitialization (`OnDeinit`).

8. **Runtime Efficient & Broker Adaptive**
   - Early returns in `OnTick` eliminate unnecessary CPU cycles.
   - Automatic execution filling mode detection (`ORDER_FILLING_FOK`, `ORDER_FILLING_IOC`, `ORDER_FILLING_RETURN`) ensures compatibility across all Forex, CFD, Indices, Crypto, and Futures brokers.

---

## 📋 Input Parameters

| Parameter | Type | Default | Description |
| :--- | :---: | :---: | :--- |
| **`InpRangeStartHour`** | `int` | `3` | Range Start Hour (0 – 23) |
| **`InpRangeStartMin`** | `int` | `0` | Range Start Minute (0 – 59) |
| **`InpRangeEndHour`** | `int` | `6` | Range End Hour (0 – 23) |
| **`InpRangeEndMin`** | `int` | `0` | Range End Minute (0 – 59) |
| **`InpCloseAllHour`** | `int` | `20` | Close All Hour (0 – 23) |
| **`InpCloseAllMin`** | `int` | `0` | Close All Minute (0 – 59) |
| **`InpEntryToleranceMin`** | `int` | `30` | Max minutes past Range End allowed to enter (0 = unlimited until Close All) |
| **`InpLotSizeMode`** | `enum` | `LOT_SIZE_FIXED` | Position sizing mode: Fixed Lot, % Balance, % Equity, or Fixed Cash Risk |
| **`InpFixedLot`** | `double` | `0.10` | Fixed Lot Size (used when Mode = Fixed Lot) |
| **`InpRiskPercent`** | `double` | `1.0` | Risk percentage per trade (used when Mode = % Balance or % Equity) |
| **`InpRiskAmount`** | `double` | `50.0` | Fixed monetary cash risk per trade (used when Mode = Fixed Risk) |
| **`InpSLRangeFactor`** | `double` | `1.0` | Stop Loss Factor (SL distance = `Range Size * Factor`) |
| **`InpTPRangeFactor`** | `double` | `1.5` | Take Profit Factor (TP distance = `Range Size * Factor`) |
| **`InpWithoutTP`** | `bool` | `false` | If `true`, trade has no TP and runs open until SL or Close All Time |
| **`InpMaxSpreadPoints`** | `double` | `50.0` | Max spread allowed in points (0 to disable spread check) |
| **`InpDrawVisuals`** | `bool` | `true` | Draw Range Box and Breakout Levels on the chart |
| **`InpBoxColor`** | `color` | `clrDodgerBlue` | Color of the range rectangle box |
| **`InpBuyColor`** | `color` | `clrMediumSeaGreen` | Color of the High breakout / Buy Stop level |
| **`InpSellColor`** | `color` | `clrCrimson` | Color of the Low breakout / Sell Stop level |
| **`InpLineWidth`** | `int` | `2` | Width of the breakout level trendlines |
| **`InpShowDashboard`** | `bool` | `true` | Show on-chart HUD information comment |
| **`InpEnableOCO`** | `bool` | `true` | `true` = OCO (1 side only), `false` = Allow both sides in 1 day (no cancellation) |
| **`InpMagicNumber`** | `ulong` | `20260930` | Unique EA magic number to track trades and orders |
| **`InpDeviationPoints`** | `ulong` | `10` | Maximum slippage allowed in points |
| **`InpTradeComment`** | `string` | `"RBO_MQL5"` | Comment attached to orders and deals |

---

## 🛠 Installation Instructions

1. Open **MetaTrader 5**.
2. Click **File -> Open Data Folder** (or press `Ctrl + Shift + D`).
3. Navigate to `MQL5/Experts/`.
4. Copy `RangeBreakout_EA.mq5` (source) and `RangeBreakout_EA.ex5` (compiled binary) into `MQL5/Experts/` (or a subfolder like `MQL5/Experts/Breakout/`).
5. In MT5, open the **Navigator** panel (`Ctrl + N`), right-click on **Expert Advisors**, and click **Refresh**.
6. Drag **RangeBreakout_EA** onto any chart (e.g., EURUSD, GBPUSD, XAUUSD, NAS100).
7. In the **Common** tab, ensure **Allow Algo Trading** is checked.
8. Set your desired hours, risk amount, and multipliers in the **Inputs** tab and click **OK**.

---

## 🔬 MT5 Strategy Tester & Optimization

Because all time parameters are integers (`InpRangeStartHour`, `InpRangeEndHour`, `InpCloseAllHour`, etc.), you can easily optimize:

1. Open the MT5 Strategy Tester (`Ctrl + R`).
2. Select `RangeBreakout_EA.ex5`.
3. In the **Inputs** tab, check the box next to:
   - `InpRangeStartHour`: Start = `0`, Step = `1`, Stop = `4`
   - `InpRangeEndHour`: Start = `5`, Step = `1`, Stop = `9`
   - `InpSLRangeFactor`: Start = `0.5`, Step = `0.25`, Stop = `1.5`
   - `InpTPRangeFactor`: Start = `1.0`, Step = `0.5`, Stop = `3.0`
4. Choose **Fast genetic based algorithm** or **Every tick based on real ticks**.
5. Click **Start** to find the optimal breakout session times and risk-reward ratios for your instrument.

---

## 🛡 Trade Execution Example

Suppose:
- **Symbol**: EURUSD
- **InpLotSizeMode**: `LOT_SIZE_FIXED` (or `LOT_SIZE_PERCENT_BALANCE` / `LOT_SIZE_PERCENT_EQUITY`)
- **InpFixedLot**: `0.10`
- **Range High**: `1.08500`
- **Range Low**: `1.08200`
- **Range Size**: `0.00300` (300 points / 30 pips)
- **InpSLRangeFactor**: `1.0` (SL distance = 300 points)
- **InpTPRangeFactor**: `1.5` (TP distance = 450 points)

When Range End is reached:
- **Buy Stop**: Entry = `1.08500`, Lots = `0.10` (or dynamically computed % risk), SL = `1.08200`, TP = `1.08950`
- **Sell Stop**: Entry = `1.08200`, Lots = `0.10` (or dynamically computed % risk), SL = `1.08500`, TP = `1.07750`
- If Buy Stop triggers: The Sell Stop at `1.08200` is **cancelled (OCO)**.
- If neither SL nor TP is hit by `InpCloseAllHour:InpCloseAllMin`, the trade is forcefully closed at market.
