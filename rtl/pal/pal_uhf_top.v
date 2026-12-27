// =============================================================================
// Module: pal_uhf_top
// Project: pin2tv (UHF DS-13 471.250 MHz PAL-D/K + 477.750 MHz FM Sound Console)
// Device: Xilinx Spartan-6 xc6slx9-2ftg256 (ALINX AX309, Strict Verilog-2001)
// Clock Architecture (0.000 ppm):
//   50.00 MHz (T8) -> DCM_CLKGEN (29/25) = 58.000 MHz
//   -> PLL_ADV (x13 = 754.000 MHz VCO)
//        ├── CLKOUT0 (div 2 = 377.000 MHz) -> BUFPLL (DIVIDE=4) -> OSERDES2 (K16)
//        └── CLKOUT1 (div 8 =  94.250 MHz) -> BUFG (logic & exact 6032 clks/PAL line)
//   3rd Nyquist Zone (no spectral inversion):
//     - Vision : 377.000 +  94.250 = 471.250000 MHz (China UHF DS-13)
//     - Audio  : 377.000 + 100.750 = 477.750000 MHz (+6.500 MHz PAL-D/K "Ode to Joy")
//
// Front-Panel Console:
//   - KEY1 (C3) : Cycle 4 test cards (PAt-01 .. PAt-04)
//   - KEY2 (D3) : Toggle dS- On (BP-DSM Video+Audio) <-> CAr-On (Max-Power OOK)
//   - KEY3 (E4) : Toggle RF transmit ON / OFF
//   - KEY4 (E3) : Toggle buzzer beep mute
//   - 6-digit 7-seg : Idle " 471.25" (or "rF OFF"), 1.5 s popup on key press
//   - 4 LEDs        : [0]=Lock, [1]=1 Hz VSync, [2]=RF ON, [3]=dS- On (off=CAr-On)
// =============================================================================

`timescale 1ns / 1ps

module pal_uhf_top (
    input  wire       sys_clk,    // 50 MHz crystal oscillator (T8)
    input  wire       sys_rst_n,  // Active-low reset push-button (L3)
    input  wire [3:0] key_n,      // Active-low KEY1..KEY4 (C3, D3, E4, E3)
    output wire [3:0] led,        // Active-high LED0..LED3 (P4, N5, P5, M6)
    output wire [7:0] seg_n,      // Active-low 7-seg segments DIG[7:0]
    output wire [5:0] sel_n,      // Active-low 7-seg digit enables SEL[5:0]
    output wire       buzzer_n,   // Active-low buzzer (J11)
    output wire       rf_out      // Single-pin 471.250 MHz UHF RF output (J2 Pin 3 = K16)
);

    // Character codes matching seg7_panel.v
    localparam [5:0] CH_0     = 6'd0;
    localparam [5:0] CH_1     = 6'd1;
    localparam [5:0] CH_2     = 6'd2;
    localparam [5:0] CH_3     = 6'd3;
    localparam [5:0] CH_4     = 6'd4;
    localparam [5:0] CH_5     = 6'd5;
    localparam [5:0] CH_7     = 6'd7;
    localparam [5:0] CH_A     = 6'd10;
    localparam [5:0] CH_b     = 6'd11;
    localparam [5:0] CH_C     = 6'd12;
    localparam [5:0] CH_d     = 6'd13;
    localparam [5:0] CH_E     = 6'd14;
    localparam [5:0] CH_F     = 6'd15;
    localparam [5:0] CH_n     = 6'd16;
    localparam [5:0] CH_O     = 6'd17;
    localparam [5:0] CH_P     = 6'd18;
    localparam [5:0] CH_r     = 6'd19;
    localparam [5:0] CH_S     = 6'd20;
    localparam [5:0] CH_t     = 6'd21;
    localparam [5:0] CH_DASH  = 6'd23;
    localparam [5:0] CH_BLANK = 6'd31;

    // 1.5 s popup duration @ 94.250 MHz = 141,375,000 cycles
    localparam [27:0] POPUP_CYCLES = 28'd141375000;

    // -------------------------------------------------------------------------
    // 1. 0.000 ppm UHF Clock Tree (50 MHz -> 58 MHz -> 754 VCO -> 377 / 94.25 MHz)
    // -------------------------------------------------------------------------
    wire clk_sys;
    wire ioclk;
    wire serdesstrobe;
    wire all_locked;
    wire rst_n;

    pal_rf_clkgen #(
        .DCM_M            (29),
        .DCM_D            (25),
        .DCM_MD_MAX       (1.2),
        .PLL_MULT         (13),
        .PLL_CLKIN_PERIOD (17.241)
    ) u_clkgen (
        .sys_clk        (sys_clk),
        .sys_rst_n      (sys_rst_n),
        .clk_sys        (clk_sys),
        .ioclk          (ioclk),
        .serdesstrobe   (serdesstrobe),
        .all_locked     (all_locked),
        .sys_rst_sync_n (rst_n)
    );

    // -------------------------------------------------------------------------
    // 2. Front-Panel Console Keys (KEY1..KEY4, 20 ms debounce @ 94.250 MHz)
    // -------------------------------------------------------------------------
    wire [3:0] key_press;

    key_debounce #(
        .NUM_KEYS        (4),
        .DEBOUNCE_CYCLES (1885000)
    ) u_keys (
        .clk       (clk_sys),
        .rst_n     (rst_n),
        .key_n     (key_n),
        .key_state (),
        .key_press (key_press)
    );

    reg [1:0]  pattern_sel;    // 0..3 -> PAt-01 .. PAt-04
    reg        ds_mode;        // 1 = dS- On (BP-DSM Video+Audio), 0 = CAr-On (Max OOK)
    reg        rf_en;          // 1 = RF ON (default)
    reg        beep_mute;      // 0 = beep enabled (default)

    reg [1:0]  popup_kind;     // 0=PAT, 1=MOD, 2=RF, 3=BEEP
    reg [27:0] popup_cnt;
    reg        beep_trigger;

    always @(posedge clk_sys) begin
        if (!rst_n) begin
            pattern_sel  <= 2'd0;
            ds_mode      <= 1'b1; // Default: full PAL-D/K grayscale + 6.5 MHz Ode to Joy
            rf_en        <= 1'b1;
            beep_mute    <= 1'b0;
            popup_kind   <= 2'd0;
            popup_cnt    <= 28'd0;
            beep_trigger <= 1'b0;
        end else begin
            beep_trigger <= 1'b0;

            if (popup_cnt != 28'd0) begin
                popup_cnt <= popup_cnt - 28'd1;
            end

            if (key_press[0]) begin
                pattern_sel  <= pattern_sel + 2'd1;
                popup_kind   <= 2'd0;
                popup_cnt    <= POPUP_CYCLES;
                beep_trigger <= 1'b1;
            end else if (key_press[1]) begin
                ds_mode      <= ~ds_mode;
                popup_kind   <= 2'd1;
                popup_cnt    <= POPUP_CYCLES;
                beep_trigger <= 1'b1;
            end else if (key_press[2]) begin
                rf_en        <= ~rf_en;
                popup_kind   <= 2'd2;
                popup_cnt    <= POPUP_CYCLES;
                beep_trigger <= 1'b1;
            end else if (key_press[3]) begin
                beep_mute    <= ~beep_mute;
                popup_kind   <= 2'd3;
                popup_cnt    <= POPUP_CYCLES;
                beep_trigger <= beep_mute;
            end
        end
    end

    // -------------------------------------------------------------------------
    // 3. Buzzer Confirmation Beep (40 ms @ 94.250 MHz)
    // -------------------------------------------------------------------------
    buzzer_beep #(
        .BEEP_CYCLES (3770000)
    ) u_buzzer (
        .clk      (clk_sys),
        .rst_n    (rst_n),
        .trigger  (beep_trigger),
        .mute     (beep_mute),
        .buzzer_n (buzzer_n)
    );

    // -------------------------------------------------------------------------
    // 4. 6-Digit 7-Segment Display Formatter
    //    Idle: " 471.25" (UHF DS-13 471.25 MHz) or "rF OFF"
    //    Popup (1.5 s): "PAt-01".."PAt-04", "dS- On"/"CAr-On", "rF  On"/"rF OFF", "bEEP 1"/"bEEP 0"
    // -------------------------------------------------------------------------
    reg [5:0] d5, d4, d3, d2, d1, d0;
    reg [5:0] dp_mask;

    always @(*) begin
        dp_mask = 6'b000000;
        if (popup_cnt != 28'd0) begin
            case (popup_kind)
                2'd0: begin // PAt-01 .. PAt-04
                    d5 = CH_P; d4 = CH_A; d3 = CH_t; d2 = CH_DASH; d1 = CH_0;
                    case (pattern_sel)
                        2'd0:    d0 = CH_1;
                        2'd1:    d0 = CH_2;
                        2'd2:    d0 = CH_3;
                        default: d0 = CH_4;
                    endcase
                end
                2'd1: begin // dS- On  /  CAr-On
                    if (ds_mode) begin
                        d5 = CH_d; d4 = CH_S; d3 = CH_DASH; d2 = CH_BLANK; d1 = CH_O; d0 = CH_n;
                    end else begin
                        d5 = CH_C; d4 = CH_A; d3 = CH_r; d2 = CH_DASH; d1 = CH_O; d0 = CH_n;
                    end
                end
                2'd2: begin // rF  On  /  rF OFF
                    if (rf_en) begin
                        d5 = CH_r; d4 = CH_F; d3 = CH_BLANK; d2 = CH_BLANK; d1 = CH_O; d0 = CH_n;
                    end else begin
                        d5 = CH_r; d4 = CH_F; d3 = CH_BLANK; d2 = CH_O; d1 = CH_F; d0 = CH_F;
                    end
                end
                default: begin // bEEP 1 / bEEP 0
                    d5 = CH_b; d4 = CH_E; d3 = CH_E; d2 = CH_P; d1 = CH_BLANK;
                    d0 = beep_mute ? CH_0 : CH_1;
                end
            endcase
        end else if (!rf_en) begin
            d5 = CH_r; d4 = CH_F; d3 = CH_BLANK; d2 = CH_O; d1 = CH_F; d0 = CH_F;
        end else begin
            // Steady " 471.25" (UHF DS-13 471.25 MHz)
            d5 = CH_BLANK; d4 = CH_4; d3 = CH_7; d2 = CH_1; d1 = CH_2; d0 = CH_5;
            dp_mask = 6'b000100; // Decimal point after '1' -> 471.25
        end
    end

    seg7_panel #(
        .DIGIT_CYCLES (94250)
    ) u_seg7 (
        .clk     (clk_sys),
        .rst_n   (rst_n),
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
    // 5. Strict 625-Line / 50 Hz PAL-D Sync & Test Card @ 94.250 MHz (6032 clks/line)
    // -------------------------------------------------------------------------
    wire        sync_active;
    wire        video_active;
    wire        vsync_pulse;
    wire [12:0] active_x;
    wire [9:0]  frame_y;

    pal_sync_gen #(
        .HALF_LINE_CLKS (3016),
        .HSYNC_CLKS     (443),
        .EQ_CLKS        (221),
        .BROAD_CLKS     (2573),
        .ACTIVE_START   (990),
        .ACTIVE_END     (5890)
    ) u_pal_sync (
        .clk          (clk_sys),
        .rst_n        (rst_n),
        .sync_active  (sync_active),
        .blank_active (),
        .video_active (video_active),
        .field_odd    (),
        .vsync_pulse  (vsync_pulse),
        .active_x     (active_x),
        .frame_y      (frame_y),
        .hl_idx       (),
        .h_half_cnt   ()
    );

    wire       tc_sync;
    wire [7:0] tc_env_amp;

    pal_testcard_mono #(
        .ACTIVE_PX (613)
    ) u_testcard (
        .clk          (clk_sys),
        .rst_n        (rst_n),
        .pattern_sel  (pattern_sel),
        .sync_active  (sync_active),
        .video_active (video_active),
        .vsync_pulse  (vsync_pulse),
        .active_x     (active_x),
        .frame_y      (frame_y),
        .out_sync     (tc_sync),
        .env_amp      (tc_env_amp)
    );

    // -------------------------------------------------------------------------
    // 6. 6.5 MHz PAL-D/K FM Sound ("Ode to Joy") + 377 Mbps 3rd-Nyquist UHF Modulator
    //    + Spartan-6 OSERDES2 (4:1 SDR, D1=t0 earliest -> D4=t3 latest)
    // -------------------------------------------------------------------------
    wire signed [23:0] fm_dev_step;

    pal_audio_melody #(
        .STEP_CYCLES (23562500),   // 0.25 s @ 94.250 MHz
        .GAP_CYCLES  (2356250),    // 25 ms articulation gap
        .INC_C5      (32'd23844),  // 523.25 Hz @ 94.250 MHz
        .INC_D5      (32'd26764),  // 587.33 Hz
        .INC_E5      (32'd30042),  // 659.25 Hz
        .INC_F5      (32'd31828),  // 698.46 Hz
        .INC_G5      (32'd35726)   // 783.99 Hz
    ) u_audio_melody (
        .clk         (clk_sys),
        .rst_n       (rst_n),
        .fm_dev_step (fm_dev_step)
    );

    wire [3:0] rf_bits;

    rf_uhf_mod_1bit u_rf_uhf_mod (
        .clk         (clk_sys),
        .rst_n       (rst_n),
        .rf_en       (rf_en),
        .ds_mode     (ds_mode),
        .is_sync     (tc_sync),
        .env_amp     (tc_env_amp),
        .fm_dev_step (fm_dev_step),
        .rf_bits     (rf_bits)
    );

    // OSERDES2 (4:1 SDR): verified against Xilinx OSERDES2.v & UG381 Table 3-8
    //   LSB-first transmission order: D1 (t0) -> D2 (t1) -> D3 (t2) -> D4 (t3)
    OSERDES2 #(
        .DATA_RATE_OQ   ("SDR"),
        .DATA_RATE_OT   ("SDR"),
        .DATA_WIDTH     (4),
        .OUTPUT_MODE    ("SINGLE_ENDED"),
        .SERDES_MODE    ("NONE"),
        .TRAIN_PATTERN  (0)
    ) u_oserdes_rf (
        .OQ        (rf_out),
        .TQ        (),
        .SHIFTOUT1 (),
        .SHIFTOUT2 (),
        .SHIFTOUT3 (),
        .SHIFTOUT4 (),
        .CLK0      (ioclk),
        .CLK1      (1'b0),
        .CLKDIV    (clk_sys),
        .D1        (rf_bits[0]),
        .D2        (rf_bits[1]),
        .D3        (rf_bits[2]),
        .D4        (rf_bits[3]),
        .IOCE      (serdesstrobe),
        .OCE       (1'b1),
        .RST       (~rst_n),
        .SHIFTIN1  (1'b0),
        .SHIFTIN2  (1'b0),
        .SHIFTIN3  (1'b0),
        .SHIFTIN4  (1'b0),
        .T1        (1'b0),
        .T2        (1'b0),
        .T3        (1'b0),
        .T4        (1'b0),
        .TCE       (1'b0),
        .TRAIN     (1'b0)
    );

    // -------------------------------------------------------------------------
    // 7. 4 Status LEDs
    //    led[0]: Clock tree locked (DCM + PLL + BUFPLL)
    //    led[1]: 1 Hz VSync heartbeat (toggles every 25 fields @ 50 Hz)
    //    led[2]: RF transmit enabled
    //    led[3]: 1 = dS- On (BP-DSM Video+Audio), 0 = CAr-On (Max OOK)
    // -------------------------------------------------------------------------
    reg [4:0] field_cnt;
    reg       vsync_hb;

    always @(posedge clk_sys) begin
        if (!rst_n) begin
            field_cnt <= 5'd0;
            vsync_hb  <= 1'b0;
        end else if (vsync_pulse) begin
            if (field_cnt == 5'd24) begin
                field_cnt <= 5'd0;
                vsync_hb  <= ~vsync_hb;
            end else begin
                field_cnt <= field_cnt + 5'd1;
            end
        end
    end

    assign led[0] = all_locked;
    assign led[1] = vsync_hb;
    assign led[2] = rf_en;
    assign led[3] = ds_mode;

endmodule
