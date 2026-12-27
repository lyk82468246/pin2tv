// =============================================================================
// Module: rf_probe_top
// Project: pin2tv (Hardware Bring-Up Diagnostic Target — Zero OSERDES2/BUFPLL/DCM)
// Device: Xilinx Spartan-6 xc6slx9-2ftg256 (ALINX AX309, Strict Verilog-2001)
// Architecture:
//   - Single PLL_BASE from 50 MHz (T8): VCO = 50 * 14 = 700.000 MHz
//       ├── CLKOUT0 (div 4)  = 175.000 MHz -> BUFG -> ODDR2 -> K16 (J2 Pin 3, DRIVE=24)
//       └── CLKOUT1 (div 14) =  50.000 MHz -> BUFG -> Console & counters
//   - 175.000 MHz full 3.3 Vpp fundamental (+14 dBm, 3rd harmonic at 525.000 MHz UHF!)
//   - 3 Diagnostic Modes (KEY1 cycles, KEY3 RF ON/OFF, KEY4 Buzzer mute):
//       Mode 0 (" 175.00"): 175.000 MHz gated ON/OFF at 600 Hz (bold zebra stripes + hum)
//       Mode 1 (" 175.C0"): 100% continuous unmodulated 175.000 MHz pure CW carrier
//       Mode 2 ("1H.tESt"): 1 Hz slow DC toggle (0 V / 3.3 V) on K16 synced to LED3
//                           for 1-second physical multimeter/LED pin verification!
// =============================================================================

`timescale 1ns / 1ps

module rf_probe_top (
    input  wire       sys_clk,    // 50 MHz crystal oscillator (T8)
    input  wire       sys_rst_n,  // Active-low reset push-button (L3)
    input  wire [3:0] key_n,      // Active-low KEY1..KEY4 (C3, D3, E4, E3)
    output wire [3:0] led,        // Active-high LED0..LED3 (P4, N5, P5, M6)
    output wire [7:0] seg_n,      // Active-low 7-seg segments DIG[7:0]
    output wire [5:0] sel_n,      // Active-low 7-seg digit enables SEL[5:0]
    output wire       buzzer_n,   // Active-low buzzer (J11)
    output wire       rf_out      // J2 Pin 3 (K16), DRIVE=24, SLEW=FAST
);

    // Character codes matching seg7_panel.v
    localparam [5:0] CH_0     = 6'd0;
    localparam [5:0] CH_1     = 6'd1;
    localparam [5:0] CH_5     = 6'd5;
    localparam [5:0] CH_7     = 6'd7;
    localparam [5:0] CH_b     = 6'd11;
    localparam [5:0] CH_C     = 6'd12;
    localparam [5:0] CH_E     = 6'd14;
    localparam [5:0] CH_F     = 6'd15;
    localparam [5:0] CH_n     = 6'd16;
    localparam [5:0] CH_O     = 6'd17;
    localparam [5:0] CH_P     = 6'd18;
    localparam [5:0] CH_r     = 6'd19;
    localparam [5:0] CH_S     = 6'd20;
    localparam [5:0] CH_t     = 6'd21;
    localparam [5:0] CH_H     = 6'd24;
    localparam [5:0] CH_BLANK = 6'd31;

    // 1.5 s popup @ 50 MHz = 75,000,000 cycles
    localparam [26:0] POPUP_CYCLES = 27'd75000000;

    // -------------------------------------------------------------------------
    // 1. Minimal Single PLL_BASE Clocking (Zero DCM, Zero BUFPLL, Zero OSERDES2)
    //    50 MHz * 14 = 700 MHz VCO -> CLKOUT0 = 175.000 MHz, CLKOUT1 = 50.000 MHz
    // -------------------------------------------------------------------------
    wire clk_50m_ibufg;
    wire pll_clkfb;
    wire pll_clkout0;
    wire pll_clkout1;
    wire pll_locked;
    wire clk_175m;
    wire clk_50m;

    IBUFG u_ibufg_sys (
        .I (sys_clk),
        .O (clk_50m_ibufg)
    );

    PLL_BASE #(
        .BANDWIDTH             ("OPTIMIZED"),
        .CLKFBOUT_MULT         (14),      // 50 * 14 = 700.000 MHz VCO
        .CLKFBOUT_PHASE        (0.0),
        .CLKIN_PERIOD          (20.0),
        .CLKOUT0_DIVIDE        (4),       // 175.000 MHz -> ODDR2
        .CLKOUT0_DUTY_CYCLE    (0.5),
        .CLKOUT0_PHASE         (0.0),
        .CLKOUT1_DIVIDE        (14),      //  50.000 MHz -> Logic
        .CLKOUT1_DUTY_CYCLE    (0.5),
        .CLKOUT1_PHASE         (0.0),
        .CLKOUT2_DIVIDE        (14),
        .CLKOUT3_DIVIDE        (14),
        .CLKOUT4_DIVIDE        (14),
        .CLKOUT5_DIVIDE        (14),
        .COMPENSATION          ("INTERNAL"),
        .DIVCLK_DIVIDE         (1),
        .REF_JITTER            (0.010),
        .RESET_ON_LOSS_OF_LOCK ("FALSE")
    ) u_pll_base (
        .CLKFBOUT (pll_clkfb),
        .CLKOUT0  (pll_clkout0),
        .CLKOUT1  (pll_clkout1),
        .CLKOUT2  (),
        .CLKOUT3  (),
        .CLKOUT4  (),
        .CLKOUT5  (),
        .LOCKED   (pll_locked),
        .CLKFBIN  (pll_clkfb),
        .CLKIN    (clk_50m_ibufg),
        .RST      (~sys_rst_n)
    );

    BUFG u_bufg_175m (
        .I (pll_clkout0),
        .O (clk_175m)
    );

    BUFG u_bufg_50m (
        .I (pll_clkout1),
        .O (clk_50m)
    );

    // Synchronized active-low reset in 50 MHz domain
    reg [2:0] rst50_pipe;
    wire      rst_async_n = sys_rst_n & pll_locked;

    always @(posedge clk_50m or negedge rst_async_n) begin
        if (!rst_async_n) rst50_pipe <= 3'b000;
        else              rst50_pipe <= {rst50_pipe[1:0], 1'b1};
    end
    wire rst50_n = rst50_pipe[2];

    // -------------------------------------------------------------------------
    // 2. Keys, Buzzer & Mode Control (50 MHz domain)
    //    KEY1: Cycle 3 modes (0=175.00 zebra, 1=175.C0 CW, 2=1H.tESt pin check)
    //    KEY3: Toggle RF output ON/OFF
    //    KEY4: Toggle buzzer mute
    // -------------------------------------------------------------------------
    wire [3:0] key_press;

    key_debounce #(
        .NUM_KEYS        (4),
        .DEBOUNCE_CYCLES (1000000)  // 20 ms @ 50 MHz
    ) u_keys (
        .clk       (clk_50m),
        .rst_n     (rst50_n),
        .key_n     (key_n),
        .key_state (),
        .key_press (key_press)
    );

    reg [1:0]  probe_mode;    // 0=175.00 (600Hz OOK), 1=175.C0 (CW), 2=1H.tESt (1Hz DC)
    reg        rf_en;
    reg        beep_mute;
    reg [1:0]  popup_kind;    // 1=RF, 2=BEEP
    reg [26:0] popup_cnt;
    reg        beep_trigger;

    always @(posedge clk_50m) begin
        if (!rst50_n) begin
            probe_mode   <= 2'd0;
            rf_en        <= 1'b1;
            beep_mute    <= 1'b0;
            popup_kind   <= 2'd0;
            popup_cnt    <= 27'd0;
            beep_trigger <= 1'b0;
        end else begin
            beep_trigger <= 1'b0;

            if (popup_cnt != 27'd0) begin
                popup_cnt <= popup_cnt - 27'd1;
            end

            if (key_press[0]) begin
                probe_mode   <= (probe_mode == 2'd2) ? 2'd0 : (probe_mode + 2'd1);
                popup_cnt    <= 27'd0; // Mode name shows directly on 7-seg
                beep_trigger <= 1'b1;
            end else if (key_press[2]) begin
                rf_en        <= ~rf_en;
                popup_kind   <= 2'd1;
                popup_cnt    <= POPUP_CYCLES;
                beep_trigger <= 1'b1;
            end else if (key_press[3]) begin
                beep_mute    <= ~beep_mute;
                popup_kind   <= 2'd2;
                popup_cnt    <= POPUP_CYCLES;
                beep_trigger <= beep_mute;
            end
        end
    end

    buzzer_beep #(
        .BEEP_CYCLES (2000000)  // 40 ms @ 50 MHz
    ) u_buzzer (
        .clk      (clk_50m),
        .rst_n    (rst50_n),
        .trigger  (beep_trigger),
        .mute     (beep_mute),
        .buzzer_n (buzzer_n)
    );

    // -------------------------------------------------------------------------
    // 3. 1 Hz Heartbeat & 600 Hz Zebra-Stripe Modulation Generators (50 MHz)
    // -------------------------------------------------------------------------
    reg [24:0] cnt_1hz;
    reg        hb_1hz;

    always @(posedge clk_50m) begin
        if (!rst50_n) begin
            cnt_1hz <= 25'd0;
            hb_1hz  <= 1'b0;
        end else if (cnt_1hz == 25'd24999999) begin
            cnt_1hz <= 25'd0;
            hb_1hz  <= ~hb_1hz;
        end else begin
            cnt_1hz <= cnt_1hz + 25'd1;
        end
    end

    reg [15:0] cnt_600hz;
    reg        mod_600hz;

    always @(posedge clk_50m) begin
        if (!rst50_n) begin
            cnt_600hz <= 16'd0;
            mod_600hz <= 1'b0;
        end else if (cnt_600hz == 16'd41666) begin
            cnt_600hz <= 16'd0;
            mod_600hz <= ~mod_600hz;
        end else begin
            cnt_600hz <= cnt_600hz + 16'd1;
        end
    end

    // Desired ODDR2 (D0, D1) levels in 50 MHz domain:
    //   - RF OFF         : (0, 0) -> steady 0 V
    //   - Mode 0 (175.00): mod_600hz ? (1, 0) [175 MHz] : (0, 0) [0 V]
    //   - Mode 1 (175.C0): (1, 0) -> continuous 175 MHz 50% square wave
    //   - Mode 2 (1H.tESt): (hb_1hz, hb_1hz) -> 1 Hz 0 V / 3.3 V DC toggle!
    reg d0_50m, d1_50m;
    always @(posedge clk_50m) begin
        if (!rst50_n || !rf_en) begin
            d0_50m <= 1'b0;
            d1_50m <= 1'b0;
        end else begin
            case (probe_mode)
                2'd0: begin d0_50m <= mod_600hz; d1_50m <= 1'b0;   end
                2'd1: begin d0_50m <= 1'b1;      d1_50m <= 1'b0;   end
                default: begin d0_50m <= hb_1hz; d1_50m <= hb_1hz; end
            endcase
        end
    end

    // -------------------------------------------------------------------------
    // 4. 2-FF CDC into 175 MHz Domain + Spartan-6 ODDR2 Output on K16
    // -------------------------------------------------------------------------
    reg d0_s1, d0_s2;
    reg d1_s1, d1_s2;

    always @(posedge clk_175m) begin
        d0_s1 <= d0_50m;
        d0_s2 <= d0_s1;
        d1_s1 <= d1_50m;
        d1_s2 <= d1_s1;
    end

    ODDR2 #(
        .DDR_ALIGNMENT ("NONE"),
        .INIT          (1'b0),
        .SRTYPE        ("SYNC")
    ) u_oddr_rf (
        .Q  (rf_out),
        .C0 (clk_175m),
        .C1 (~clk_175m),
        .CE (1'b1),
        .D0 (d0_s2),
        .D1 (d1_s2),
        .R  (1'b0),
        .S  (1'b0)
    );

    // -------------------------------------------------------------------------
    // 5. 6-Digit 7-Segment Display (" 175.00" / " 175.C0" / "1H.tESt" / "rF OFF")
    // -------------------------------------------------------------------------
    reg [5:0] d5, d4, d3, d2, d1, d0;
    reg [5:0] dp_mask;

    always @(*) begin
        dp_mask = 6'b000000;
        if (popup_cnt != 27'd0) begin
            if (popup_kind == 2'd1) begin
                if (rf_en) begin
                    d5 = CH_r; d4 = CH_F; d3 = CH_BLANK; d2 = CH_BLANK; d1 = CH_O; d0 = CH_n;
                end else begin
                    d5 = CH_r; d4 = CH_F; d3 = CH_BLANK; d2 = CH_O; d1 = CH_F; d0 = CH_F;
                end
            end else begin
                d5 = CH_b; d4 = CH_E; d3 = CH_E; d2 = CH_P; d1 = CH_BLANK;
                d0 = beep_mute ? CH_0 : CH_1;
            end
        end else if (!rf_en) begin
            d5 = CH_r; d4 = CH_F; d3 = CH_BLANK; d2 = CH_O; d1 = CH_F; d0 = CH_F;
        end else begin
            case (probe_mode)
                2'd0: begin // " 175.00"
                    d5 = CH_BLANK; d4 = CH_1; d3 = CH_7; d2 = CH_5; d1 = CH_0; d0 = CH_0;
                    dp_mask = 6'b000100;
                end
                2'd1: begin // " 175.C0"
                    d5 = CH_BLANK; d4 = CH_1; d3 = CH_7; d2 = CH_5; d1 = CH_C; d0 = CH_0;
                    dp_mask = 6'b000100;
                end
                default: begin // "1H.tESt"
                    d5 = CH_1; d4 = CH_H; d3 = CH_t; d2 = CH_E; d1 = CH_S; d0 = CH_t;
                    dp_mask = 6'b010000;
                end
            endcase
        end
    end

    seg7_panel #(
        .DIGIT_CYCLES (50000)  // 1 ms/digit @ 50 MHz
    ) u_seg7 (
        .clk     (clk_50m),
        .rst_n   (rst50_n),
        .char5   (d5),
        .char4   (d4),
        .char3   (d3),
        .char2   (d2),
        .char1   (d1),
        .char0   (d0),
        .dp_mask (dp_mask),
        .seg_n   (seg_n),
        .sel_n   (sel_n)
    );

    // -------------------------------------------------------------------------
    // 6. Status LEDs
    //    led[0]: pll_locked
    //    led[1]: 1 Hz heartbeat
    //    led[2]: RF output enabled
    //    led[3]: Mode 2 (1H.tESt) mirrors K16 1 Hz toggle; Mode 0/1 indicates 600 Hz mod
    // -------------------------------------------------------------------------
    assign led[0] = pll_locked;
    assign led[1] = hb_1hz;
    assign led[2] = rf_en;
    assign led[3] = (probe_mode == 2'd2) ? (rf_en & hb_1hz) : (probe_mode == 2'd0);

endmodule
