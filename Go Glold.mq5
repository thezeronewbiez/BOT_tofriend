//+------------------------------------------------------------------+
//|                                ThongThong_Gold_Ultimate_V87.0    |
//|                 Logic: Escalating Defense + Time & Cooldown Shield|
//|                 Status: REAL MONEY INSTITUTIONAL GRADE 100%      |
//+------------------------------------------------------------------+
#property strict
#include <Trade\Trade.mqh>
#include <Trade\PositionInfo.mqh>

enum ENUM_TRADE_DIR { DIR_BUY_ONLY, DIR_SELL_ONLY, DIR_BOTH };

input group "--- 0. Security & License ---"
input long        InpAccountNumber   = 0;                 
input datetime    InpExpiryDate      = D'2026.04.31 23:59:59'; 

input group "--- 1. Entry Strategy ---"
input ENUM_TRADE_DIR InpTradeDirection = DIR_BOTH;        
input int         InpFastEMA     = 10;            
input int         InpSlowEMA     = 30;            
input int         InpMainBBPeriod= 20;            
input double      InpMainBBDev   = 2.0;           
input int         InpEmaFilterPts= 50;            
input int         InpEQBlockDist = 900;           
input int         InpSlippage    = 100;           

input group "--- 2. Fixed Recovery Grid ---"
input int         InpMaxLayers   = 15;            
input double      InpInitialLot  = 0.01;          
input double      InpLotAdd      = 0.02;          
input int         InpBaseGrid    = 300;           

input group "--- 3. SMC STRUCTURE & ESCALATING PAUSE ---"
input int         InpM5PauseTrigger      = 6;       // ระดับ 2: ผิดทาง 6 ไม้ขึ้นไป (ไม้ที่ 7) รอ M5 ปิด 2 แท่ง
input int         InpDeepPauseTrigger    = 7;       // ระดับ 3: ผิดทาง 7 ไม้ขึ้นไป รอ M1 ปิด 3 แท่ง
input int         InpStructureLookback   = 50;      // TF M5 จำนวน 50 แท่ง
input int         InpEQTolerance         = 200;     // ระยะเบี่ยงเบนปิด/เปิด 200 จุด
input double      InpMaxLot              = 2.00;    // Max Lot Protection สำหรับทุกไม้

input group "--- 4. Normal Profit Target ---"
input double      InpBaseMultiplier  = 100.0;     
input double      InpGapMultiplier   = 250.0;     

input group "--- 5. Equity & Spread Protection ---"
input int         InpMaxSpread       = 40;       
input double      InpTargetProfitPct = 100.0;     
input double      InpMaxDDPct        = 100.0;     
input double      InpMaxDD_USD       = 100000.0;    
input int         InpHardSL          = 100000;     

input group "--- 6. Smart Flash Spike Protection ---"
input bool        Use_Spike_Protect     = false;    
input int         Spike_Range_Point     = 1500;    
input int         Spike_Time_Sec        = 60;       
input int         Spike_Range_Point_2   = 2000;    
input int         Spike_Time_Sec_2      = 600;      
input int         Monitor_Bars          = 2;         

input group "--- 7. AUTO NEWS & TIME FILTER ---"
input bool        Use_News_Filter       = false;      
input int         News_Before_Mins      = 30;        // 🌟 ปิดก่อนข่าว 30 นาที
input int         News_After_Mins       = 30;        // 🌟 เปิดหลังข่าว 30 นาที
input string      News_Currency         = "USD";     
input bool        Use_Friday_Close      = true;      
input int         Friday_Close_Hour     = 22;        
input bool        Use_Daily_Pause       = true;      // 🌟 หยุดเทรดก่อนปิดตลาดรายวัน
input int         Daily_Pause_Hour      = 23;        // 🌟 หยุดตั้งแต่ 23:00 (60 นาทีก่อนเที่ยงคืน)

input group "--- 8. Dashboard Visuals ---"
input int         InpFontSize       = 10;        
input color       InpTxtColor       = clrWhite;  
input color       InpBgColor        = clrBlack;  

// --- Global Variables ---
CTrade            trade;
int               magicNum = 2030; 
double            maxSeenProfit = 0, currentMaxDD = 0, max_dd_money = 0; 
datetime          lastSpikeTime = 0, lastTradeTime = 0, lastGridTime = 0;             
int               spikeDirection = 0;            
string            systemStatus = "INITIALIZING...", signalStatus = "WAITING...";   
bool              isSoftStop = false;            
string            gvar_dd_name, gvar_reset_name, gvar_dd_money_name; 
datetime          customResetTime = 0; 

// Lock & Kill System
bool              isClosingBasket = false;
datetime          lastAsyncCloseTime = 0;
datetime          lastBasketCloseTime = 0; // 🌟 จดจำเวลาปิดไม้ออเดอร์ล่าสุดสำหรับ Cooldown 1 นาที

// Anti-Spam Memory
datetime          lastTradeM1Bar = 0;   
datetime          lastRadarM5Bar = 0;   

// M5 Logic State Variables
int               m5_buy_touch = 0, m5_sell_touch = 0; 
bool              m5_buy_paused = false, m5_sell_paused = false;

double            cachedTotalProfit = 0, cachedTotalLots = 0;
double            currentGridDist = 0, currentDynamicTarget = 0;
int               cachedPositions = -1;
string            evalDir = "NONE";
bool              ui_EmaTrend=false, ui_EmaGap=false, ui_M1Candle=false, ui_PricePush=false, ui_M5BBBlock=false, ui_EQSafe=true;

// Structure Memory (M5 V-Shape Absolute Extreme)
double            struct_EQH = 0, struct_EQL = 0;
bool              isStructureBroken = false;

int               hEMA_Fast, hEMA_Slow, hRSI_M1, hBB_M1, hBB_Main, hEMA10_M5, hBB_M5, hRSI_Main;

//+------------------------------------------------------------------+
bool AutoSetFillPolicy() {
    int filling = (int)SymbolInfoInteger(_Symbol, SYMBOL_FILLING_MODE);
    if ((filling & SYMBOL_FILLING_FOK) != 0) { trade.SetTypeFilling(ORDER_FILLING_FOK); return true; } 
    else if ((filling & SYMBOL_FILLING_IOC) != 0) { trade.SetTypeFilling(ORDER_FILLING_IOC); return true; } 
    else { trade.SetTypeFilling(ORDER_FILLING_RETURN); return true; }
    return false;
}

int OnInit() {
    if(InpAccountNumber > 0 && AccountInfoInteger(ACCOUNT_LOGIN) != InpAccountNumber) return INIT_FAILED;
    if(TimeCurrent() > InpExpiryDate) return INIT_FAILED;

    trade.SetExpertMagicNumber(magicNum);
    trade.SetDeviationInPoints(InpSlippage);
    AutoSetFillPolicy(); 

    if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED)) Alert("⚠️ Please Enable Algo Trading!");
    
    hEMA_Fast = iMA(_Symbol, _Period, InpFastEMA, 0, MODE_EMA, PRICE_CLOSE);
    hEMA_Slow = iMA(_Symbol, _Period, InpSlowEMA, 0, MODE_EMA, PRICE_CLOSE);
    hRSI_M1   = iRSI(_Symbol, PERIOD_M1, 14, PRICE_CLOSE);
    hBB_M1    = iBands(_Symbol, PERIOD_M1, 20, 0, 2.0, PRICE_CLOSE);
    hBB_Main  = iBands(_Symbol, _Period, InpMainBBPeriod, 0, InpMainBBDev, PRICE_CLOSE);
    hEMA10_M5 = iMA(_Symbol, PERIOD_M5, 10, 0, MODE_EMA, PRICE_CLOSE);
    hBB_M5    = iBands(_Symbol, PERIOD_M5, 20, 0, 2.0, PRICE_CLOSE);
    hRSI_Main = iRSI(_Symbol, _Period, 14, PRICE_CLOSE); 
    
    if(hEMA_Fast==INVALID_HANDLE || hEMA_Slow==INVALID_HANDLE || hBB_Main==INVALID_HANDLE || hEMA10_M5==INVALID_HANDLE || hBB_M5==INVALID_HANDLE || hRSI_Main==INVALID_HANDLE) return INIT_FAILED;

    ChartIndicatorAdd(0, 0, hEMA_Fast);
    ChartIndicatorAdd(0, 0, hEMA_Slow);
    ChartIndicatorAdd(0, 0, hBB_Main);

    gvar_dd_name = "TT_MaxDD_" + IntegerToString(magicNum) + "_" + _Symbol;
    gvar_dd_money_name = "TT_MaxDD_Money_" + IntegerToString(magicNum) + "_" + _Symbol; 
    gvar_reset_name = "TT_ResetT_" + IntegerToString(magicNum) + "_" + _Symbol;
    
    if(GlobalVariableCheck(gvar_dd_name)) currentMaxDD = GlobalVariableGet(gvar_dd_name); else { GlobalVariableSet(gvar_dd_name, 0); currentMaxDD = 0; }
    if(GlobalVariableCheck(gvar_dd_money_name)) max_dd_money = GlobalVariableGet(gvar_dd_money_name); else { GlobalVariableSet(gvar_dd_money_name, 0); max_dd_money = 0; } 
    if(GlobalVariableCheck(gvar_reset_name)) customResetTime = (datetime)MathRound(GlobalVariableGet(gvar_reset_name)); else { GlobalVariableSet(gvar_reset_name, (double)TimeCurrent()); customResetTime = TimeCurrent(); }

    ChartSetInteger(0, CHART_COLOR_BACKGROUND, InpBgColor); 
    ChartSetInteger(0, CHART_MODE, CHART_CANDLES);
    
    UpdateLifetimeStats(true); 
    CreateDashboard();
    return(INIT_SUCCEEDED);
}

void OnDeinit(const int reason) { 
    if(reason == REASON_REMOVE) CloseAllPositionsFast(); 
    ObjectsDeleteAll(0, "TT_"); 
    IndicatorRelease(hEMA_Fast); IndicatorRelease(hEMA_Slow); 
    IndicatorRelease(hRSI_M1);  
    IndicatorRelease(hBB_M1); IndicatorRelease(hBB_Main);
    IndicatorRelease(hEMA10_M5); IndicatorRelease(hBB_M5); IndicatorRelease(hRSI_Main);
}

void OnTick() {
    if(_Point == 0) return;
    if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED) || !AccountInfoInteger(ACCOUNT_TRADE_ALLOWED)) {
        systemStatus = "ALGO TRADE DISABLED"; RefreshDashboard(); return;
    }

    int buys = CountBuys();
    int sells = CountSells();
    int totalPos = buys + sells;

    if(isClosingBasket) {
        if(totalPos > 0) {
            systemStatus = "LOCKED: FORCE CLOSING ALL...";
            signalStatus = "KILLING POSITIONS!";
            if(TimeCurrent() - lastAsyncCloseTime >= 1) { CloseAllPositionsFast(); }
            RefreshDashboard();
            return; 
        } else {
            isClosingBasket = false;
            isStructureBroken = false; 
            m5_buy_touch = 0; m5_sell_touch = 0; 
            m5_buy_paused = false; m5_sell_paused = false;
        }
    }
    
    currentGridDist = InpBaseGrid;

    if(totalPos != cachedPositions) { 
        UpdateLifetimeStats(true); 
        
        // 🌟 เก็บเวลาเมื่อออเดอร์ถูกปิดรวบจนพอร์ตว่าง
        if(totalPos == 0 && cachedPositions > 0) {
            lastBasketCloseTime = TimeCurrent();
        }
        
        cachedPositions = totalPos; 
        if(totalPos == 0) { 
            m5_buy_touch = 0; m5_sell_touch = 0; 
            m5_buy_paused = false; m5_sell_paused = false; 
            currentDynamicTarget = 0; 
            isStructureBroken = false; 
        } 
    }

    double bal = AccountInfoDouble(ACCOUNT_BALANCE);
    double eq  = AccountInfoDouble(ACCOUNT_EQUITY);
    double current_floating = GetCurrentProfit();

    if(current_floating < 0 && MathAbs(current_floating) > max_dd_money) {
        max_dd_money = MathAbs(current_floating); GlobalVariableSet(gvar_dd_money_name, max_dd_money);
    }

    if(bal > 0) {
        if(InpMaxDDPct > 0) {
            double ddPct = ((bal - eq) / bal) * 100.0;
            if(ddPct > currentMaxDD) { currentMaxDD = ddPct; GlobalVariableSet(gvar_dd_name, currentMaxDD); }
            if(ddPct >= InpMaxDDPct) { isClosingBasket = true; systemStatus = "STOPPED: MAX DD % HIT!"; isSoftStop = true; return; }
        }
        if(InpMaxDD_USD > 0 && current_floating <= -MathAbs(InpMaxDD_USD)) {
            isClosingBasket = true; systemStatus = "STOPPED: MAX DD USD HIT!"; isSoftStop = true; return;
        }
    }

    if(Use_Friday_Close && IsFridayCloseTime()) { isClosingBasket = true; systemStatus = "FRIDAY CLOSE (NO TRADE)"; return; }
    
    if(totalPos > 0) CheckSmartBasketExit(buys, sells); 

    bool canOpenInitial = true, canOpenGrid = true;
    double currentSpread = SymbolInfoInteger(_Symbol, SYMBOL_SPREAD);

    if(totalPos > 0) {
        UpdateM5GridState(buys, sells);
        UpdateStructureRadar(); 
    }

    double fast[1], slow[1]; int currentTrend = 0;
    if(CopyBuffer(hEMA_Fast, 0, 0, 1, fast) == 1 && CopyBuffer(hEMA_Slow, 0, 0, 1, slow) == 1) {
        if(fast[0] > slow[0]) currentTrend = 1; else if(fast[0] < slow[0]) currentTrend = -1;
    }

    if(lastSpikeTime > 0) { if((spikeDirection == -1 && currentTrend == 1) || (spikeDirection == 1 && currentTrend == -1)) { lastSpikeTime = 0; spikeDirection = 0; } }

    // 🌟 จัดลำดับความสำคัญของการป้องกันด้านเวลาและสถานะ
    if(isSoftStop) { systemStatus = (totalPos > 0) ? "SOFT STOP: CLEARING BASKET..." : "STOPPED BY USER"; canOpenInitial = false; }
    else if(InpTargetProfitPct > 0 && bal > 0 && GetTodayProfit() >= (bal * (InpTargetProfitPct / 100.0))) { systemStatus = "TARGET REACHED: " + DoubleToString(InpTargetProfitPct, 1) + "%"; canOpenInitial = false; }
    else if(IsNewsTime()) { systemStatus = "PAUSED: RED NEWS DETECTED"; canOpenInitial = false; canOpenGrid = false; } 
    else if(Use_Daily_Pause && IsDailyCloseTime()) { systemStatus = "PAUSED: DAILY CLOSE (LAST 60 MIN)"; canOpenInitial = false; canOpenGrid = false; } // 🌟 ปิดระบบก่อน 60 นาที
    else if(totalPos == 0 && TimeCurrent() - lastBasketCloseTime < 60) { systemStatus = "COOLDOWN 1 MIN AFTER CLOSE"; canOpenInitial = false; } // 🌟 แช่แข็ง 1 นาทีหลังปิดออเดอร์
    else if(Use_Spike_Protect && IsFlashSpikeCondition(currentTrend)) { systemStatus = (lastSpikeTime > 0 && TimeCurrent() - lastSpikeTime >= (uint)(Monitor_Bars * 60)) ? "PAUSED: WAITING M1 REVERSAL" : "PAUSED: SPIKE AGAINST TREND"; canOpenInitial = false; canOpenGrid = false; } 
    else if(currentSpread > InpMaxSpread) { systemStatus = "PAUSED: SPREAD > " + IntegerToString(InpMaxSpread); canOpenInitial = false; canOpenGrid = false; } 
    else if(TimeCurrent() > InpExpiryDate) { systemStatus = "LICENSE EXPIRED!"; canOpenInitial = false; canOpenGrid = false; }
    else { systemStatus = "SCANNING MARKET..."; }

    if(totalPos == 0) {
        ScanInitialSignal(canOpenInitial);
    } else {
        if(canOpenGrid) {
            bool isBrokenBuy = CheckIfStructureBroken(POSITION_TYPE_BUY);
            bool isBrokenSell = CheckIfStructureBroken(POSITION_TYPE_SELL);
            
            double m5_c1 = iClose(_Symbol, PERIOD_M5, 1), m5_o1 = iOpen(_Symbol, PERIOD_M5, 1);
            double m5_c2 = iClose(_Symbol, PERIOD_M5, 2), m5_o2 = iOpen(_Symbol, PERIOD_M5, 2);

            // 🌟 ลอจิก Escalating Defense: บังคับรอแท่งเทียนตามระดับ
            if (buys > 0 && sells == 0) {
                if (isBrokenBuy) { // 🔴 ระดับ 3: โครงสร้างพัง (รอ M1 3 แท่ง)
                    CheckRecoveryGrid(POSITION_TYPE_BUY, 3); 
                    if(StringFind(signalStatus, "SEEKING") < 0) {
                        signalStatus = "CHoCH EQL BROKEN! WAITING 3 GREEN M1...";
                    }
                } 
                else if (buys >= InpM5PauseTrigger) { // 🟡 ระดับ 2: 6 ไม้ขึ้นไป (ไม้ที่ 7 รอ M5 2 แท่ง)
                    if(m5_c1 > m5_o1 && m5_c2 > m5_o2) {
                        if (!m5_buy_paused) {
                            CheckRecoveryGrid(POSITION_TYPE_BUY, 1); 
                            if(StringFind(signalStatus, "SEEKING") < 0) signalStatus = "M5 CONFIRMED! RECOVERING BUYS...";
                        } else {
                            signalStatus = "PAUSED: M5 REVERSAL. WAITING 2 GREEN M1...";
                        }
                    } else {
                        signalStatus = IntegerToString(buys) + " TRADES! WAITING 2 GREEN M5 CNDL...";
                    }
                }
                else { // 🟢 ระดับ 1: ไม้ 1-5 (แก้ปกติ)
                    if (!m5_buy_paused) {
                        CheckRecoveryGrid(POSITION_TYPE_BUY, 1); 
                        if(StringFind(signalStatus, "SEEKING") < 0) signalStatus = "HOLDING BUYS (GRID ACTIVE)...";
                    } else {
                        signalStatus = "PAUSED: M5 REVERSAL. WAITING 2 GREEN M1...";
                    }
                }
            }
            else if (sells > 0 && buys == 0) {
                if (isBrokenSell) { // 🔴 ระดับ 3: โครงสร้างพัง
                    CheckRecoveryGrid(POSITION_TYPE_SELL, 3); 
                    if(StringFind(signalStatus, "SEEKING") < 0) {
                        signalStatus = "CHoCH EQH BROKEN! WAITING 3 RED M1...";
                    }
                } 
                else if (sells >= InpM5PauseTrigger) { // 🟡 ระดับ 2: 6 ไม้ขึ้นไป
                    if(m5_c1 < m5_o1 && m5_c2 < m5_o2) {
                        if (!m5_sell_paused) {
                            CheckRecoveryGrid(POSITION_TYPE_SELL, 1); 
                            if(StringFind(signalStatus, "SEEKING") < 0) signalStatus = "M5 CONFIRMED! RECOVERING SELLS...";
                        } else {
                            signalStatus = "PAUSED: M5 REVERSAL. WAITING 2 RED M1...";
                        }
                    } else {
                        signalStatus = IntegerToString(sells) + " TRADES! WAITING 2 RED M5 CNDL...";
                    }
                }
                else { // 🟢 ระดับ 1: ไม้ 1-5 (แก้ปกติ)
                    if (!m5_sell_paused) {
                        CheckRecoveryGrid(POSITION_TYPE_SELL, 1); 
                        if(StringFind(signalStatus, "SEEKING") < 0) signalStatus = "HOLDING SELLS (GRID ACTIVE)...";
                    } else {
                        signalStatus = "PAUSED: M5 REVERSAL. WAITING 2 RED M1...";
                    }
                }
            }
            // 🌟 กรณีผู้ใช้เปิดออเดอร์มือเข้ามาปนกัน 2 ฝั่ง (Manual Hedge Recovery)
            else if (buys > 0 && sells > 0) {
                double bL = GetTotalLotByType(POSITION_TYPE_BUY);
                double sL = GetTotalLotByType(POSITION_TYPE_SELL);

                if (bL >= sL) { 
                    if (isBrokenBuy) {
                        CheckRecoveryGrid(POSITION_TYPE_BUY, 3); 
                        if(StringFind(signalStatus, "SEEKING") < 0) signalStatus = "HEDGE MODE: RECOVERING BUYS (3 M1 CNDL)!";
                    }
                    else if (buys >= InpM5PauseTrigger) {
                        if(m5_c1 > m5_o1 && m5_c2 > m5_o2) {
                            CheckRecoveryGrid(POSITION_TYPE_BUY, 1);
                            if(StringFind(signalStatus, "SEEKING") < 0) signalStatus = "HEDGE M5 OK: RECOVERING BUYS...";
                        } else {
                            signalStatus = "HEDGE " + IntegerToString(buys) + " TRADES! WAITING 2 GREEN M5...";
                        }
                    }
                    else {
                        CheckRecoveryGrid(POSITION_TYPE_BUY, 1); 
                        if(StringFind(signalStatus, "SEEKING") < 0) signalStatus = "HEDGE MODE: RECOVERING BUYS...";
                    }
                }
                else { 
                    if (isBrokenSell) {
                        CheckRecoveryGrid(POSITION_TYPE_SELL, 3); 
                        if(StringFind(signalStatus, "SEEKING") < 0) signalStatus = "HEDGE MODE: RECOVERING SELLS (3 M1 CNDL)!";
                    }
                    else if (sells >= InpM5PauseTrigger) {
                        if(m5_c1 < m5_o1 && m5_c2 < m5_o2) {
                            CheckRecoveryGrid(POSITION_TYPE_SELL, 1);
                            if(StringFind(signalStatus, "SEEKING") < 0) signalStatus = "HEDGE M5 OK: RECOVERING SELLS...";
                        } else {
                            signalStatus = "HEDGE " + IntegerToString(sells) + " TRADES! WAITING 2 RED M5...";
                        }
                    }
                    else {
                        CheckRecoveryGrid(POSITION_TYPE_SELL, 1); 
                        if(StringFind(signalStatus, "SEEKING") < 0) signalStatus = "HEDGE MODE: RECOVERING SELLS...";
                    }
                }
            }
        } else signalStatus = "GRID PAUSED (PROTECTION)"; 
    }

    RefreshDashboard(); 
}

// 🌟 ระบบค้นหา EQL/EQH แบบ V-Shape Absolute (M5 50 แท่ง)
void UpdateStructureRadar() {
    datetime currentM5 = iTime(_Symbol, PERIOD_M5, 0);
    if(currentM5 == lastRadarM5Bar) return; 
    
    if(Bars(_Symbol, PERIOD_M5) <= InpStructureLookback + 1) return;
    
    double h[], l[], o[], c[];
    int copied_h = CopyHigh(_Symbol, PERIOD_M5, 1, InpStructureLookback, h);
    int copied_l = CopyLow(_Symbol, PERIOD_M5, 1, InpStructureLookback, l);
    int copied_o = CopyOpen(_Symbol, PERIOD_M5, 1, InpStructureLookback, o);
    int copied_c = CopyClose(_Symbol, PERIOD_M5, 1, InpStructureLookback, c);
    
    if(copied_h < 2 || copied_l < 2 || copied_o < 2 || copied_c < 2) return; 

    ArraySetAsSeries(h, true); ArraySetAsSeries(l, true);
    ArraySetAsSeries(o, true); ArraySetAsSeries(c, true);

    double temp_EQH = 0;
    double temp_EQL = 9999999.0;
    double tol = InpEQTolerance * _Point;

    for(int i = 0; i < copied_h - 1; i++) {
        double o_older = o[i+1], c_older = c[i+1], h_older = h[i+1], l_older = l[i+1];
        double o_newer = o[i],   c_newer = c[i],   h_newer = h[i],   l_newer = l[i];

        if(c_older > o_older && c_newer < o_newer) {
            if(MathAbs(c_older - o_newer) <= tol) {
                double local_high = MathMax(h_older, h_newer);
                if(local_high > temp_EQH) temp_EQH = local_high; 
            }
        }

        if(c_older < o_older && c_newer > o_newer) {
            if(MathAbs(c_older - o_newer) <= tol) {
                double local_low = MathMin(l_older, l_newer);
                if(local_low < temp_EQL) temp_EQL = local_low; 
            }
        }
    }

    struct_EQH = temp_EQH;
    struct_EQL = (temp_EQL == 9999999.0) ? 0.0 : temp_EQL;

    if(struct_EQH == 0 && struct_EQL == 0) {
        isStructureBroken = false;
    }
    
    lastRadarM5Bar = currentM5;
}

// 🌟 ยืนยันการทะลุด้วย M5 Close
bool CheckIfStructureBroken(ENUM_POSITION_TYPE currentHoldDir) {
    if(isStructureBroken) return true; 
    
    double m5_close = iClose(_Symbol, PERIOD_M5, 1); 
    if(m5_close == 0) return false;
    
    if(currentHoldDir == POSITION_TYPE_BUY && struct_EQL > 0 && m5_close < struct_EQL) {
        isStructureBroken = true;
        return true;
    }
    if(currentHoldDir == POSITION_TYPE_SELL && struct_EQH > 0 && m5_close > struct_EQH) {
        isStructureBroken = true;
        return true;
    }
    return false;
}

// 🌟 M5 Pauser & M1 Unpauser
void UpdateM5GridState(int buys, int sells) {
    if(Bars(_Symbol, PERIOD_M5) < 5) return;
    double bbU_m5[1], bbL_m5[1], ema_m5[1];
    if(CopyBuffer(hBB_M5, 1, 0, 1, bbU_m5) < 1 || CopyBuffer(hBB_M5, 2, 0, 1, bbL_m5) < 1 || CopyBuffer(hEMA10_M5, 0, 0, 1, ema_m5) < 1) return;

    double h_m5 = iHigh(_Symbol, PERIOD_M5, 0), l_m5 = iLow(_Symbol, PERIOD_M5, 0);
    double m1_c1 = iClose(_Symbol, PERIOD_M1, 1), m1_o1 = iOpen(_Symbol, PERIOD_M1, 1);
    double m1_c2 = iClose(_Symbol, PERIOD_M1, 2), m1_o2 = iOpen(_Symbol, PERIOD_M1, 2);

    if(buys > 0) {
        if(h_m5 >= bbU_m5[0]) m5_buy_touch = 1; 
        if(m5_buy_touch == 1 && l_m5 <= ema_m5[0]) m5_buy_paused = true; 
        
        if(m5_buy_paused && m1_c1 > m1_o1 && m1_c2 > m1_o2) { 
            m5_buy_paused = false; 
            m5_buy_touch = 0; 
        }
    } else { m5_buy_paused = false; m5_buy_touch = 0; }

    if(sells > 0) {
        if(l_m5 <= bbL_m5[0]) m5_sell_touch = -1; 
        if(m5_sell_touch == -1 && h_m5 >= ema_m5[0]) m5_sell_paused = true; 
        
        if(m5_sell_paused && m1_c1 < m1_o1 && m1_c2 < m1_o2) { 
            m5_sell_paused = false; 
            m5_sell_touch = 0; 
        }
    } else { m5_sell_paused = false; m5_sell_touch = 0; }
}

// 🌟 สแกนออเดอร์แรกพร้อมการบล็อกระยะปลอดภัยด้วย RSI
void ScanInitialSignal(bool allowTrading) {
    double fastEMA[], slowEMA[];
    double midBB[], upperBB[], lowerBB[];
    if(CopyBuffer(hEMA_Fast, 0, 0, 3, fastEMA) != 3 || CopyBuffer(hEMA_Slow, 0, 0, 3, slowEMA) != 3) return;
    
    int available_bars = Bars(_Symbol, _Period);
    int lookback = MathMin(100, available_bars - 1);
    if(lookback < 10) return; 
    
    if(CopyBuffer(hBB_Main, 0, 0, lookback, midBB) < lookback || CopyBuffer(hBB_Main, 1, 0, lookback, upperBB) < lookback || CopyBuffer(hBB_Main, 2, 0, lookback, lowerBB) < lookback) return;

    ArraySetAsSeries(fastEMA, true); ArraySetAsSeries(slowEMA, true);
    ArraySetAsSeries(midBB, true); ArraySetAsSeries(upperBB, true); ArraySetAsSeries(lowerBB, true);
    
    double c1 = iClose(_Symbol, _Period, 1), currentAsk = SymbolInfoDouble(_Symbol, SYMBOL_ASK), currentBid = SymbolInfoDouble(_Symbol, SYMBOL_BID);

    double highest_close_in_wave = 0, lowest_close_in_wave = 999999;
    if(c1 > midBB[1]) { for(int i=1; i<lookback; i++) { double c = iClose(_Symbol, _Period, i); if(c > midBB[i]) { if(c > highest_close_in_wave) highest_close_in_wave = c; } else break; } }
    else if(c1 < midBB[1]) { for(int i=1; i<lookback; i++) { double c = iClose(_Symbol, _Period, i); if(c < midBB[i]) { if(c < lowest_close_in_wave) lowest_close_in_wave = c; } else break; } }
    
    double o1_m1 = iOpen(_Symbol, PERIOD_M1, 1), c1_m1 = iClose(_Symbol, PERIOD_M1, 1);
    double o2_m1 = iOpen(_Symbol, PERIOD_M1, 2), c2_m1 = iClose(_Symbol, PERIOD_M1, 2);
    
    double midBB_m1[]; if(CopyBuffer(hBB_M1, 0, 0, 3, midBB_m1) != 3) return; ArraySetAsSeries(midBB_m1, true);

    bool m1_is2Red = (c1_m1 < o1_m1 && c2_m1 < o2_m1), m1_is2Green = (c1_m1 > o1_m1 && c2_m1 > o2_m1);
    bool m1_upperSide = (c1_m1 > midBB_m1[1] || c2_m1 > midBB_m1[2]), m1_lowerSide = (c1_m1 < midBB_m1[1] || c2_m1 < midBB_m1[2]);
    bool blockBuyM1 = (m1_is2Red && m1_upperSide), blockSellM1 = (m1_is2Green && m1_lowerSide);

    double bbU_m5[1], bbL_m5[1];
    if(CopyBuffer(hBB_M5, 1, 0, 1, bbU_m5) < 1 || CopyBuffer(hBB_M5, 2, 0, 1, bbL_m5) < 1) return;
    bool blockBuyM5Edge = (currentAsk >= bbU_m5[0]);
    bool blockSellM5Edge = (currentBid <= bbL_m5[0]);

    double ema_ema_dist = (fastEMA[0] - slowEMA[0]) / _Point;      
    double mid_ema_dist = (midBB[0] - fastEMA[0]) / _Point;        

    double rsi_main[]; 
    if(CopyBuffer(hRSI_Main, 0, 0, 2, rsi_main) < 2) return;
    ArraySetAsSeries(rsi_main, true);
    bool rsi_hook_up = (rsi_main[0] > rsi_main[1]);
    bool rsi_hook_down = (rsi_main[0] < rsi_main[1]);

    bool canBuy  = (InpTradeDirection == DIR_BUY_ONLY  || InpTradeDirection == DIR_BOTH);
    bool canSell = (InpTradeDirection == DIR_SELL_ONLY || InpTradeDirection == DIR_BOTH);

    if(c1 > midBB[1] && fastEMA[0] > midBB[0] && fastEMA[0] > slowEMA[0]) {
        evalDir = "BUY"; ui_EmaTrend = true; ui_EmaGap = (ema_ema_dist >= InpEmaFilterPts); ui_M1Candle = !blockBuyM1; ui_PricePush = (currentAsk > highest_close_in_wave); ui_M5BBBlock = !blockBuyM5Edge;
        
        bool isEqBlock = (struct_EQH > 0 && rsi_hook_up && MathAbs(struct_EQH - currentAsk) / _Point <= InpEQBlockDist);
        ui_EQSafe = !isEqBlock;

        if(allowTrading) {
            if(!canBuy) signalStatus = "BLOCKED: SELL ONLY MODE";
            else if(!ui_EmaGap) signalStatus = "BUY WAIT: EMA GAP < " + IntegerToString(InpEmaFilterPts); 
            else if(!ui_M5BBBlock) signalStatus = "BUY BLOCKED: PRICE TOUCHING UPPER BB M5";
            else if(!ui_M1Candle) signalStatus = "BUY BLOCKED: M1 Shows 2 Red Candles";
            else if(!ui_PricePush) signalStatus = "BUY WAIT: Ask must break Max Close"; 
            else if(!ui_EQSafe) signalStatus = "BUY BLOCKED: NEAR EQH (< " + IntegerToString(InpEQBlockDist) + " Pts)"; 
            else if(ui_EmaTrend && ui_EmaGap && ui_M5BBBlock && ui_M1Candle && ui_PricePush && ui_EQSafe) {
                if(TimeCurrent() - lastTradeTime >= 3) { OpenTrade(POSITION_TYPE_BUY, InpInitialLot, "TREND BUY"); signalStatus = "BUY SIGNAL CONFIRMED!"; } else signalStatus = "COOLDOWN 3 SEC...";
            }
        }
    } 
    else if(c1 < midBB[1] && fastEMA[0] < midBB[0] && fastEMA[0] < slowEMA[0]) {
        evalDir = "SELL"; ui_EmaTrend = true; ui_EmaGap = (mid_ema_dist >= InpEmaFilterPts); ui_M1Candle = !blockSellM1; ui_PricePush = (currentBid < lowest_close_in_wave); ui_M5BBBlock = !blockSellM5Edge;
        
        bool isEqBlock = (struct_EQL > 0 && rsi_hook_down && MathAbs(currentBid - struct_EQL) / _Point <= InpEQBlockDist);
        ui_EQSafe = !isEqBlock;

        if(allowTrading) {
            if(!canSell) signalStatus = "BLOCKED: BUY ONLY MODE";
            else if(!ui_EmaGap) signalStatus = "SELL WAIT: EMA GAP < " + IntegerToString(InpEmaFilterPts); 
            else if(!ui_M5BBBlock) signalStatus = "SELL BLOCKED: PRICE TOUCHING LOWER BB M5";
            else if(!ui_M1Candle) signalStatus = "SELL BLOCKED: M1 Shows 2 Green Candles";
            else if(!ui_PricePush) signalStatus = "SELL WAIT: Bid must break Min Close"; 
            else if(!ui_EQSafe) signalStatus = "SELL BLOCKED: NEAR EQL (< " + IntegerToString(InpEQBlockDist) + " Pts)"; 
            else if(ui_EmaTrend && ui_EmaGap && ui_M5BBBlock && ui_M1Candle && ui_PricePush && ui_EQSafe) {
                if(TimeCurrent() - lastTradeTime >= 3) { OpenTrade(POSITION_TYPE_SELL, InpInitialLot, "TREND SELL"); signalStatus = "SELL SIGNAL CONFIRMED!"; } else signalStatus = "COOLDOWN 3 SEC...";
            }
        }
    } else {
        evalDir = "NONE"; ui_EmaTrend = false; ui_EmaGap = false; ui_M5BBBlock = false; ui_M1Candle = false; ui_PricePush = false; ui_EQSafe = true;
        if(allowTrading) signalStatus = "WAITING TREND & BB CROSSOVER...";
    }
}

void CloseAllPositionsFast() { 
    trade.SetAsyncMode(true); 
    for(int i=PositionsTotal()-1; i>=0; i--) { 
        ulong t=PositionGetTicket(i); 
        if(PositionSelectByTicket(t) && PositionGetInteger(POSITION_MAGIC)==magicNum && PositionGetString(POSITION_SYMBOL) == _Symbol) {
            trade.PositionClose(t, (ulong)InpSlippage); 
        } 
    } 
    trade.SetAsyncMode(false); 
    lastAsyncCloseTime = TimeCurrent();
}

void CheckSmartBasketExit(int buys, int sells) { 
    double totalP = GetCurrentProfit(); 
    int totalPos = buys + sells;

    double buyLot = GetTotalLotByType(POSITION_TYPE_BUY);
    double sellLot = GetTotalLotByType(POSITION_TYPE_SELL);
    double netLot = MathAbs(buyLot - sellLot);

    if(totalPos == 1) {
        currentDynamicTarget = (buyLot > 0 ? buyLot : sellLot) * InpBaseMultiplier;
    } else {
        currentDynamicTarget = netLot * InpGapMultiplier;
        if(currentDynamicTarget <= 0) currentDynamicTarget = InpInitialLot * InpBaseMultiplier; 
    }

    if(totalP >= currentDynamicTarget) { 
        isClosingBasket = true; 
        Print("🎯 HARD TARGET REACHED! Target: $", DoubleToString(currentDynamicTarget, 2), " Profit: $", DoubleToString(totalP, 2));
    } 
}

// 🌟 ฟังก์ชันตรวจสอบข่าวแดง
bool IsNewsTime() { 
    if(!Use_News_Filter) return false; 
    static datetime last_check = 0; static bool is_news_active = false;
    if(TimeCurrent() - last_check < 60) return is_news_active; 
    last_check = TimeCurrent(); is_news_active = false;
    datetime st = TimeCurrent() - (News_After_Mins * 60); datetime et = TimeCurrent() + (News_Before_Mins * 60); 
    MqlCalendarValue v[]; 
    if(CalendarValueHistory(v, st, et, NULL, News_Currency)) { 
        for(int i=0; i<ArraySize(v); i++) { MqlCalendarEvent e; if(CalendarEventById(v[i].event_id, e) && e.importance == CALENDAR_IMPORTANCE_HIGH) { is_news_active = true; break; } } 
    } 
    return is_news_active; 
}

// 🌟 ฟังก์ชันตรวจสอบเวลาหยุดก่อนปิดตลาด 60 นาที (เวลาเซิร์ฟเวอร์)
bool IsDailyCloseTime() {
    if(!Use_Daily_Pause) return false;
    MqlDateTime dt; TimeCurrent(dt);
    // เซิร์ฟเวอร์ปิด 23:59 ดังนั้นชั่วโมงที่ 23 คือช่วง 60 นาทีสุดท้าย
    return (dt.hour >= Daily_Pause_Hour); 
}

bool IsFridayCloseTime() { MqlDateTime dt; TimeCurrent(dt); return (dt.day_of_week == 5 && dt.hour >= Friday_Close_Hour); }

bool IsFlashSpikeCondition(int currentTrendDir) { 
    if(!Use_Spike_Protect) return false; 
    if(lastSpikeTime == 0) { 
        MqlTick ticks[]; ulong current_msec = TimeCurrent() * 1000; 
        int cnt_1 = CopyTicksRange(_Symbol, ticks, COPY_TICKS_INFO, current_msec - (Spike_Time_Sec * 1000), current_msec); 
        bool spike_hit = false; int sDir = 0;
        if(cnt_1 > 0) { 
            double h = ticks[0].bid, l = ticks[0].bid; int h_idx = 0, l_idx = 0; 
            for(int i=1; i<cnt_1; i++) { if(ticks[i].bid > h) { h = ticks[i].bid; h_idx = i; } if(ticks[i].bid < l) { l = ticks[i].bid; l_idx = i; } } 
            if((h - l) / _Point >= Spike_Range_Point) { sDir = (h_idx > l_idx) ? 1 : -1; if((currentTrendDir == 1 && sDir == -1) || (currentTrendDir == -1 && sDir == 1)) spike_hit = true; } 
        } 
        if(!spike_hit) {
            int cnt_2 = CopyTicksRange(_Symbol, ticks, COPY_TICKS_INFO, current_msec - (Spike_Time_Sec_2 * 1000), current_msec); 
            if(cnt_2 > 0) { 
                double h2 = ticks[0].bid, l2 = ticks[0].bid; int h_idx2 = 0, l_idx2 = 0; 
                for(int i=1; i<cnt_2; i++) { if(ticks[i].bid > h2) { h2 = ticks[i].bid; h_idx2 = i; } if(ticks[i].bid < l2) { l2 = ticks[i].bid; l_idx2 = i; } } 
                if((h2 - l2) / _Point >= Spike_Range_Point_2) { sDir = (h_idx2 > l_idx2) ? 1 : -1; if((currentTrendDir == 1 && sDir == -1) || (currentTrendDir == -1 && sDir == 1)) spike_hit = true; } 
            }
        }
        if(spike_hit) { lastSpikeTime = TimeCurrent(); spikeDirection = sDir; return true; } 
    } 
    if(lastSpikeTime > 0) { 
        if(TimeCurrent() - lastSpikeTime < (uint)(Monitor_Bars * 60)) return true; 
        else { 
            double c1 = iClose(_Symbol, PERIOD_M1, 1), o1 = iOpen(_Symbol, PERIOD_M1, 1), c2 = iClose(_Symbol, PERIOD_M1, 2), o2 = iOpen(_Symbol, PERIOD_M1, 2); 
            double rsi_m1[]; if(CopyBuffer(hRSI_M1, 0, 1, 2, rsi_m1) <= 0) return false; 
            bool isReversed = false; 
            if (spikeDirection == -1 && c1 > o1 && c2 > o2 && rsi_m1[1] > rsi_m1[0]) isReversed = true; 
            else if (spikeDirection == 1 && c1 < o1 && c2 < o2 && rsi_m1[1] < rsi_m1[0]) isReversed = true; 
            if (isReversed) { lastSpikeTime = 0; spikeDirection = 0; return false; } else return true; 
        } 
    } 
    return false; 
}

double NormalizeVolume(double vol) { 
    double minLot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN); 
    double maxLot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX); 
    double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP); 
    if(step <= 0) return minLot; 
    int digits = 0; if(step > 0) digits = (int)MathRound(-MathLog10(step)); if(digits < 0) digits = 0;
    double cleanLot = NormalizeDouble(MathRound(vol / step) * step, digits); 
    if(cleanLot < minLot) cleanLot = minLot; if(cleanLot > maxLot) cleanLot = maxLot;
    return cleanLot; 
}

// 🌟 ระบบป้องกันเปิดไม้เบิ้ล 1M1/1Trade + โล่ป้องกัน Max Lot 2.00 เสมอ!
void OpenTrade(ENUM_POSITION_TYPE type, double lot, string comment) { 
    datetime current_m1_time = iTime(_Symbol, PERIOD_M1, 0);
    if(current_m1_time == lastTradeM1Bar) {
        Print("⚠️ SAME-BAR PROTECTION: Blocked duplicate trade in the same M1 candle.");
        return; 
    }

    double safe_lot = NormalizeVolume(lot); 
    if(safe_lot > InpMaxLot) safe_lot = NormalizeVolume(InpMaxLot); 

    double maxBrokerLot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
    if(safe_lot > maxBrokerLot) safe_lot = NormalizeVolume(maxBrokerLot); 

    double price = (type == POSITION_TYPE_BUY) ? SymbolInfoDouble(_Symbol, SYMBOL_ASK) : SymbolInfoDouble(_Symbol, SYMBOL_BID); 
    double stopLevel = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point; 
    double actualSL = InpHardSL * _Point; if(actualSL < stopLevel) actualSL = stopLevel; 
    double sl = (type == POSITION_TYPE_BUY) ? (price - actualSL) : (price + actualSL); 
    
    bool res = false; 
    if(type == POSITION_TYPE_BUY) res = trade.Buy(safe_lot, _Symbol, price, sl, 0, comment); 
    else res = trade.Sell(safe_lot, _Symbol, price, sl, 0, comment); 
    
    if(res) {
        lastTradeTime = TimeCurrent(); 
        lastGridTime = TimeCurrent(); 
        lastTradeM1Bar = current_m1_time; 
    } else {
        Print("❌ Trade Failed: ", trade.ResultRetcode(), " - ", trade.ResultComment()); 
    }
}

// 🌟 ระบบเปิดไม้แก้ (รองรับการแช่แข็ง 3 แท่ง, 2 แท่ง, หรือแก้ปกติ)
void CheckRecoveryGrid(ENUM_POSITION_TYPE type, int requiredCandles) { 
    int totalPos = CountPositions();
    if(totalPos >= InpMaxLayers) return; 
    if(TimeCurrent() - lastGridTime < 3) return; 
    
    ulong lastT = GetLastTicketByType(type); 
    if(lastT > 0 && PositionSelectByTicket(lastT)) { 
        double openP = PositionGetDouble(POSITION_PRICE_OPEN); 
        double lastLot = PositionGetDouble(POSITION_VOLUME); 
        double currP = (type == POSITION_TYPE_BUY) ? SymbolInfoDouble(_Symbol, SYMBOL_BID) : SymbolInfoDouble(_Symbol, SYMBOL_ASK); 
        double diff = (type == POSITION_TYPE_BUY) ? (openP - currP) : (currP - openP); 
        
        if(diff >= currentGridDist * _Point) { 
            double m1_c1 = iClose(_Symbol, PERIOD_M1, 1), m1_o1 = iOpen(_Symbol, PERIOD_M1, 1); 
            double m1_c2 = iClose(_Symbol, PERIOD_M1, 2), m1_o2 = iOpen(_Symbol, PERIOD_M1, 2); 
            double m1_c3 = iClose(_Symbol, PERIOD_M1, 3), m1_o3 = iOpen(_Symbol, PERIOD_M1, 3); 
            
            bool isM1Reversed = false;
            if(requiredCandles == 3) {
                isM1Reversed = (type == POSITION_TYPE_BUY && m1_c1 > m1_o1 && m1_c2 > m1_o2 && m1_c3 > m1_o3) || 
                               (type == POSITION_TYPE_SELL && m1_c1 < m1_o1 && m1_c2 < m1_o2 && m1_c3 < m1_o3);
            } else if(requiredCandles == 2) {
                isM1Reversed = (type == POSITION_TYPE_BUY && m1_c1 > m1_o1 && m1_c2 > m1_o2) || 
                               (type == POSITION_TYPE_SELL && m1_c1 < m1_o1 && m1_c2 < m1_o2);
            } else {
                isM1Reversed = (type == POSITION_TYPE_BUY && m1_c1 > m1_o1) || 
                               (type == POSITION_TYPE_SELL && m1_c1 < m1_o1); 
            }

            if(isM1Reversed) { 
                double nextLot = lastLot + InpLotAdd; 
                OpenTrade(type, nextLot, "Grid Recovery"); 
                signalStatus = "GRID OPENED!";
                isStructureBroken = false; 
            } else {
                signalStatus = "GRID: SEEKING " + IntegerToString(requiredCandles) + " CNDL REV"; 
            }
        } 
    } 
}

void UpdateLifetimeStats(bool forceFullScan) { 
    if(forceFullScan) { 
        HistorySelect(customResetTime, TimeCurrent()); cachedTotalProfit = 0; cachedTotalLots = 0; 
        for(int i=0; i<HistoryDealsTotal(); i++) { ulong t = HistoryDealGetTicket(i); if(HistoryDealGetInteger(t, DEAL_MAGIC) == magicNum && HistoryDealGetString(t, DEAL_SYMBOL) == _Symbol) { cachedTotalProfit += HistoryDealGetDouble(t, DEAL_PROFIT) + HistoryDealGetDouble(t, DEAL_SWAP); if(HistoryDealGetInteger(t, DEAL_ENTRY) == DEAL_ENTRY_IN) cachedTotalLots += HistoryDealGetDouble(t, DEAL_VOLUME); } } 
    } 
}

double GetTodayProfit() { HistorySelect(iTime(_Symbol, PERIOD_D1, 0), TimeCurrent()); double p = 0; for(int i=0; i<HistoryDealsTotal(); i++) { ulong t = HistoryDealGetTicket(i); if(HistoryDealGetInteger(t, DEAL_MAGIC) == magicNum && HistoryDealGetString(t, DEAL_SYMBOL) == _Symbol) p += HistoryDealGetDouble(t, DEAL_PROFIT) + HistoryDealGetDouble(t, DEAL_SWAP); } return p; }
double GetCurrentProfit() { double p=0; for(int i=PositionsTotal()-1; i>=0; i--) { ulong t=PositionGetTicket(i); if(PositionSelectByTicket(t) && PositionGetInteger(POSITION_MAGIC)==magicNum && PositionGetString(POSITION_SYMBOL) == _Symbol) p += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP); } return p; }
int CountPositions() { int c=0; for(int i=PositionsTotal()-1; i>=0; i--) { if(PositionSelectByTicket(PositionGetTicket(i)) && PositionGetInteger(POSITION_MAGIC)==magicNum && PositionGetString(POSITION_SYMBOL) == _Symbol) c++; } return c; }
int CountBuys() { int c=0; for(int i=PositionsTotal()-1; i>=0; i--) { ulong t=PositionGetTicket(i); if(PositionSelectByTicket(t) && PositionGetInteger(POSITION_MAGIC)==magicNum && PositionGetString(POSITION_SYMBOL) == _Symbol && PositionGetInteger(POSITION_TYPE)==POSITION_TYPE_BUY) c++; } return c; }
int CountSells() { int c=0; for(int i=PositionsTotal()-1; i>=0; i--) { ulong t=PositionGetTicket(i); if(PositionSelectByTicket(t) && PositionGetInteger(POSITION_MAGIC)==magicNum && PositionGetString(POSITION_SYMBOL) == _Symbol && PositionGetInteger(POSITION_TYPE)==POSITION_TYPE_SELL) c++; } return c; }
double GetTotalLotByType(ENUM_POSITION_TYPE type) { double total = 0; for(int i=PositionsTotal()-1; i>=0; i--) { ulong t=PositionGetTicket(i); if(PositionSelectByTicket(t) && PositionGetInteger(POSITION_MAGIC)==magicNum && PositionGetString(POSITION_SYMBOL) == _Symbol && PositionGetInteger(POSITION_TYPE)==type) total += PositionGetDouble(POSITION_VOLUME); } return total; }
ulong GetLastTicketByType(ENUM_POSITION_TYPE type) { ulong lt=0; datetime ltime=0; for(int i=PositionsTotal()-1; i>=0; i--) { ulong t=PositionGetTicket(i); if(PositionSelectByTicket(t) && PositionGetInteger(POSITION_MAGIC)==magicNum && PositionGetString(POSITION_SYMBOL) == _Symbol && PositionGetInteger(POSITION_TYPE)==type) { if(PositionGetInteger(POSITION_TIME)>ltime){ ltime=(datetime)PositionGetInteger(POSITION_TIME); lt=t; } } } return lt; }

// --- Dashboard GUI ---
void CreateDashboard() { 
    int yStart = 25, gap = 20; 
    string pN = "TT_PANEL_BG"; 
    ObjectCreate(0, pN, OBJ_RECTANGLE_LABEL, 0, 0, 0); 
    ObjectSetInteger(0, pN, OBJPROP_XDISTANCE, 10); 
    ObjectSetInteger(0, pN, OBJPROP_YDISTANCE, 10); 
    ObjectSetInteger(0, pN, OBJPROP_XSIZE, 450); 
    ObjectSetInteger(0, pN, OBJPROP_YSIZE, 690); 
    ObjectSetInteger(0, pN, OBJPROP_BGCOLOR, clrBlack); 
    ObjectSetInteger(0, pN, OBJPROP_COLOR, clrGold); 
    ObjectSetInteger(0, pN, OBJPROP_BORDER_TYPE, BORDER_FLAT); 
    ObjectSetInteger(0, pN, OBJPROP_CORNER, CORNER_LEFT_UPPER); 
    ObjectSetInteger(0, pN, OBJPROP_BACK, false); 
    ObjectSetInteger(0, pN, OBJPROP_ZORDER, 0);   
    
    CreateLabel("TT_LblTitle", 25, yStart, "THONGTHONG PRO V87.0 [TIME SHIELD & COOLDOWN]", clrGold, true); yStart += gap;
    CreateLabel("TT_LblExpiry", 25, yStart, "EXPIRES IN: -- Days, --:--:--", clrOrange); yStart += gap; 
    CreateLabel("TT_LblUptime", 25, yStart, "EA RUNTIME: 0 Yrs, 0 Mos, 0 Days, 00:00", clrSkyBlue); yStart += gap; 
    CreateLabel("TT_LblStatus", 25, yStart, "STATUS: CHECKING...", clrWhite, true); yStart += gap;
    CreateLabel("TT_LblSignal", 25, yStart, "SIGNAL: WAITING..."); yStart += gap; 
    
    CreateLabel("TT_LblSmcRadar", 25, yStart, "SMC M5 RADAR (50 BARS): SEARCHING...", clrMediumPurple, true); yStart += gap; 
    
    CreateLabel("TT_LblAtrHeader", 25, yStart, "[ 📊 GRID INFO ]", clrYellow, true); yStart += gap;
    CreateLabel("TT_LblGridDist", 25, yStart, "FIXED GRID DISTANCE: 300 Pts", clrDeepSkyBlue, true); yStart += gap+5;
    
    CreateLabel("TT_LblSpread", 25, yStart, "SPREAD: 0 / 0 Pts"); yStart += gap;
    CreateLabel("TT_LblLots", 25, yStart, "OPEN TRADES: B:0 (0.00) / S:0 (0.00)", clrCyan); yStart += gap; 
    CreateLabel("TT_LblProfit", 25, yStart, "TOTAL LIFETIME PROFIT: 0.00 $", clrLime); yStart += gap;
    CreateLabel("TT_LblDD", 25, yStart, "MAX DRAWDOWN: -$ 0.00 (0.00 %)", clrRed); yStart += gap; 
    
    CreateLabel("TT_LblCurr", 25, yStart, "FLOATING: 0.00 $ / TARGET: 0.00 $", clrYellow, true); yStart += gap+10;
    
    CreateLabel("TT_LblCondH", 25, yStart, "[ EVALUATING: NONE ]", clrGold, true); yStart += gap;
    CreateLabel("TT_LblCond1", 25, yStart, "1. EMA Trend Aligned", clrGray); yStart += gap;
    CreateLabel("TT_LblCond2", 25, yStart, "2. EMA / BB Gap >= " + IntegerToString(InpEmaFilterPts), clrGray); yStart += gap;
    CreateLabel("TT_LblCond3", 25, yStart, "3. M5 Outer BB Block (Safe Entry)", clrGray); yStart += gap;
    CreateLabel("TT_LblCond4", 25, yStart, "4. M1 Candle Action Filter", clrGray); yStart += gap; 
    CreateLabel("TT_LblCond5", 25, yStart, "5. Price Momentum (Current vs Wave)", clrGray); yStart += gap; 
    CreateLabel("TT_LblCond6", 25, yStart, "6. RSI & EQH/EQL Safe Distance", clrGray); yStart += gap+10; 
    CreateButton("TT_BtnClose", 25, yStart, 100, 25, "CLOSE ALL", clrDarkRed); CreateButton("TT_BtnReset", 130, yStart, 100, 25, "RESET ALL", clrDarkOrange); CreateButton("TT_BtnStop", 235, yStart, 100, 25, "SOFT STOP", clrDimGray); 
}

void CreateLabel(string n, int x, int y, string t, color c = clrNONE, bool isBold = false) { if(c == clrNONE) c = InpTxtColor; ObjectCreate(0,n,OBJ_LABEL,0,0,0); ObjectSetInteger(0,n,OBJPROP_XDISTANCE,x); ObjectSetInteger(0,n,OBJPROP_YDISTANCE,y); ObjectSetString(0,n,OBJPROP_TEXT,t); ObjectSetInteger(0,n,OBJPROP_COLOR,c); ObjectSetInteger(0,n,OBJPROP_FONTSIZE,InpFontSize); ObjectSetString(0,n,OBJPROP_FONT, isBold ? "Trebuchet MS Bold" : "Trebuchet MS"); ObjectSetInteger(0,n,OBJPROP_BACK, false); ObjectSetInteger(0,n,OBJPROP_ZORDER, 1); }
void CreateButton(string n, int x, int y, int w, int h, string t, color b) { ObjectCreate(0,n,OBJ_BUTTON,0,0,0); ObjectSetInteger(0,n,OBJPROP_XDISTANCE,x); ObjectSetInteger(0,n,OBJPROP_YDISTANCE,y); ObjectSetInteger(0,n,OBJPROP_XSIZE,w); ObjectSetInteger(0,n,OBJPROP_YSIZE,h); ObjectSetString(0,n,OBJPROP_TEXT,t); ObjectSetInteger(0,n,OBJPROP_BGCOLOR,b); ObjectSetInteger(0,n,OBJPROP_COLOR,clrWhite); ObjectSetString(0,n,OBJPROP_FONT,"Arial Bold"); ObjectSetInteger(0,n,OBJPROP_FONTSIZE, 9); ObjectSetInteger(0,n,OBJPROP_BACK, false); ObjectSetInteger(0,n,OBJPROP_ZORDER, 1); }

void RefreshDashboard() { 
    double currentSpread = SymbolInfoInteger(_Symbol, SYMBOL_SPREAD);
    int b = CountBuys(), s = CountSells();
    double bL = GetTotalLotByType(POSITION_TYPE_BUY), sL = GetTotalLotByType(POSITION_TYPE_SELL);
    
    string expiryText = "LICENSE EXPIRED!";
    if(InpExpiryDate > TimeCurrent()) {
        long rem = (long)(InpExpiryDate - TimeCurrent());
        int d = (int)(rem / 86400); int h = (int)((rem % 86400) / 3600); int m = (int)((rem % 3600) / 60); int sec = (int)(rem % 60);
        expiryText = StringFormat("LICENSE EXPIRES IN: %d Days, %02d:%02d:%02d", d, h, m, sec);
        ObjectSetInteger(0,"TT_LblExpiry",OBJPROP_COLOR, clrOrange);
    } else ObjectSetInteger(0,"TT_LblExpiry",OBJPROP_COLOR, clrRed);
    ObjectSetString(0,"TT_LblExpiry",OBJPROP_TEXT, expiryText);

    long uptime_sec = (long)(TimeCurrent() - customResetTime);
    int up_y = (int)(uptime_sec / 31536000); uptime_sec %= 31536000;
    int up_m = (int)(uptime_sec / 2592000);  uptime_sec %= 2592000;
    int up_d = (int)(uptime_sec / 86400);    uptime_sec %= 86400;
    int up_h = (int)(uptime_sec / 3600);     uptime_sec %= 3600;
    int up_min = (int)(uptime_sec / 60);
    string uptimeStr = StringFormat("EA RUNTIME: %d Yrs, %d Mos, %d Days, %02d:%02d", up_y, up_m, up_d, up_h, up_min);
    ObjectSetString(0, "TT_LblUptime", OBJPROP_TEXT, uptimeStr);

    ObjectSetString(0,"TT_LblStatus",OBJPROP_TEXT,"STATUS: " + systemStatus);
    ObjectSetString(0,"TT_LblSignal",OBJPROP_TEXT,"SIGNAL: " + signalStatus); 
    
    if(isStructureBroken) {
        ObjectSetString(0,"TT_LblSmcRadar",OBJPROP_TEXT,"SMC M5 RADAR: ⚠️ STRUCTURE BROKEN (3-CANDLE PAUSE)!"); 
        ObjectSetInteger(0,"TT_LblSmcRadar",OBJPROP_COLOR, clrRed);
    } else {
        string eqh_str = (struct_EQH > 0) ? DoubleToString(struct_EQH, 2) : "NOT FOUND";
        string eql_str = (struct_EQL > 0) ? DoubleToString(struct_EQL, 2) : "NOT FOUND";
        ObjectSetString(0,"TT_LblSmcRadar",OBJPROP_TEXT,StringFormat("SMC M5 RADAR (50 BARS): EQH(%s) / EQL(%s)", eqh_str, eql_str)); 
        ObjectSetInteger(0,"TT_LblSmcRadar",OBJPROP_COLOR, clrMediumPurple);
    }

    ObjectSetString(0,"TT_LblSpread",OBJPROP_TEXT,"SPREAD: " + IntegerToString((int)currentSpread) + " / Max " + IntegerToString(InpMaxSpread));
    ObjectSetString(0,"TT_LblGridDist",OBJPROP_TEXT,"FIXED GRID DISTANCE: " + IntegerToString(InpBaseGrid) + " Pts");
    ObjectSetString(0,"TT_LblLots",OBJPROP_TEXT,"OPEN TRADES: B: " + IntegerToString(b) + " ("+DoubleToString(bL,2)+") / S: " + IntegerToString(s) + " ("+DoubleToString(sL,2)+")"); 
    ObjectSetString(0,"TT_LblProfit",OBJPROP_TEXT,"TOTAL LIFETIME PROFIT: $ "+DoubleToString(cachedTotalProfit, 2)); 
    ObjectSetString(0,"TT_LblDD",OBJPROP_TEXT,"MAX DRAWDOWN: -$ "+DoubleToString(max_dd_money, 2)+" ("+DoubleToString(currentMaxDD, 2)+" %)"); 
    
    ObjectSetString(0,"TT_LblCurr",OBJPROP_TEXT,"FLOATING: $ "+DoubleToString(GetCurrentProfit(), 2) + " / TARGET: $ " + DoubleToString(currentDynamicTarget, 2)); 

    ObjectSetString(0,"TT_LblCondH",OBJPROP_TEXT,"[ EVALUATING: " + evalDir + " ]");
    if(evalDir != "NONE") {
        ObjectSetInteger(0,"TT_LblCond1",OBJPROP_COLOR, ui_EmaTrend ? clrLime : clrRed); 
        ObjectSetInteger(0,"TT_LblCond2",OBJPROP_COLOR, ui_EmaGap ? clrLime : clrRed); 
        ObjectSetInteger(0,"TT_LblCond3",OBJPROP_COLOR, ui_M5BBBlock ? clrLime : clrRed); 
        ObjectSetInteger(0,"TT_LblCond4",OBJPROP_COLOR, ui_M1Candle ? clrLime : clrRed); 
        ObjectSetInteger(0,"TT_LblCond5",OBJPROP_COLOR, ui_PricePush ? clrLime : clrRed); 
        ObjectSetInteger(0,"TT_LblCond6",OBJPROP_COLOR, ui_EQSafe ? clrLime : clrRed); 

        if(evalDir == "BUY") { 
            ObjectSetString(0,"TT_LblCond1",OBJPROP_TEXT,"1. Trend: EMA10 > MidBB & EMA30");
            ObjectSetString(0,"TT_LblCond2",OBJPROP_TEXT,"2. Gap: EMA10 - EMA30 > " + IntegerToString(InpEmaFilterPts) + " Pts");
            ObjectSetString(0,"TT_LblCond3",OBJPROP_TEXT,"3. M5 Block: Not Touching Upper BB M5"); 
            ObjectSetString(0,"TT_LblCond4",OBJPROP_TEXT,"4. M1 Filter: No 2 Red Candles at Top"); 
            ObjectSetString(0,"TT_LblCond5",OBJPROP_TEXT,"5. Price > Max Close of BB Upper Wave");
            ObjectSetString(0,"TT_LblCond6",OBJPROP_TEXT,"6. Safe Dist: Ask must be > " + IntegerToString(InpEQBlockDist) + " Pts from EQH");
        } else { 
            ObjectSetString(0,"TT_LblCond1",OBJPROP_TEXT,"1. Trend: EMA10 < MidBB & EMA30");
            ObjectSetString(0,"TT_LblCond2",OBJPROP_TEXT,"2. Gap: MidBB - EMA10 > " + IntegerToString(InpEmaFilterPts) + " Pts");
            ObjectSetString(0,"TT_LblCond3",OBJPROP_TEXT,"3. M5 Block: Not Touching Lower BB M5"); 
            ObjectSetString(0,"TT_LblCond4",OBJPROP_TEXT,"4. M1 Filter: No 2 Green Candles at Bottom"); 
            ObjectSetString(0,"TT_LblCond5",OBJPROP_TEXT,"5. Price < Min Close of BB Lower Wave"); 
            ObjectSetString(0,"TT_LblCond6",OBJPROP_TEXT,"6. Safe Dist: Bid must be > " + IntegerToString(InpEQBlockDist) + " Pts from EQL");
        }
    } else {
        ObjectSetInteger(0,"TT_LblCond1",OBJPROP_COLOR, clrGray); ObjectSetInteger(0,"TT_LblCond2",OBJPROP_COLOR, clrGray); ObjectSetInteger(0,"TT_LblCond3",OBJPROP_COLOR, clrGray); ObjectSetInteger(0,"TT_LblCond4",OBJPROP_COLOR, clrGray); ObjectSetInteger(0,"TT_LblCond5",OBJPROP_COLOR, clrGray); ObjectSetInteger(0,"TT_LblCond6",OBJPROP_COLOR, clrGray); 
        ObjectSetString(0,"TT_LblCond1",OBJPROP_TEXT,"1. EMA Trend Aligned (EMA10 & BB & EMA30)");
        ObjectSetString(0,"TT_LblCond2",OBJPROP_TEXT,"2. Required Gap > " + IntegerToString(InpEmaFilterPts) + " Pts");
        ObjectSetString(0,"TT_LblCond3",OBJPROP_TEXT,"3. M5 Outer BB Block (Safe Entry)");
        ObjectSetString(0,"TT_LblCond4",OBJPROP_TEXT,"4. M1 Candle Action Filter"); 
        ObjectSetString(0,"TT_LblCond5",OBJPROP_TEXT,"5. Wave Micro-Breakout Confirmation");
        ObjectSetString(0,"TT_LblCond6",OBJPROP_TEXT,"6. RSI & EQH/EQL Safe Distance");
    }
    if(isSoftStop) ObjectSetInteger(0, "TT_BtnStop", OBJPROP_BGCOLOR, clrDarkViolet); else ObjectSetInteger(0, "TT_BtnStop", OBJPROP_BGCOLOR, clrDimGray);
}

void OnChartEvent(const int id, const long &lparam, const double &dparam, const string &sparam) { 
    if(id==CHARTEVENT_OBJECT_CLICK) {
        if(sparam=="TT_BtnClose") { isClosingBasket = true; isSoftStop = false; }
        if(sparam=="TT_BtnReset") { 
            currentMaxDD = 0; max_dd_money = 0; customResetTime = TimeCurrent(); 
            isStructureBroken = false; struct_EQH = 0; struct_EQL = 0; lastRadarM5Bar = 0;
            m5_buy_paused = false; m5_buy_touch = 0;                   
            m5_sell_paused = false; m5_sell_touch = 0;
            GlobalVariableSet(gvar_dd_name, 0); GlobalVariableSet(gvar_dd_money_name, 0); GlobalVariableSet(gvar_reset_name, (double)customResetTime);
            UpdateLifetimeStats(true); Alert("RESET ALL STATS: DD, Profit, Lots, SMC Radar, and Runtime have been reset!"); 
        }
        if(sparam=="TT_BtnStop") { isSoftStop = !isSoftStop; if(isSoftStop) Alert("SOFT STOP ACTIVATED"); else Alert("SOFT STOP DEACTIVATED"); }
        ObjectSetInteger(0, sparam, OBJPROP_STATE, false); RefreshDashboard(); ChartRedraw();
    }
}