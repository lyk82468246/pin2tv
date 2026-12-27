// =============================================================================
// Module: pal_mono_top
// Project: pin2tv (Milestone 1 — Single-Pin 49.75 MHz PAL-D Broadcast Console)
// Device: Xilinx Spartan-6 xc6slx9-2ftg256 (ALINX AX309, Strict Verilog-2001)
// Description:
//   Complete monochrome PAL-D VHF-L DS-1 (49.75 MHz) single-pin transmitter
//   with AX309 front-panel console:
//     - RF Output : J2 Pin 3 (K16), 398 Mbps OSERDES2 4:1 SDR (0 ppm)
//     - KEY1 (C3) : Cycle 4 test patterns (PAt-01 .. PAt-04)
//     - KEY2 (D3) : Toggle modulation mode (Pure RF-PWM <-> Delta-Sigma dither)
//     - KEY3 (E4) : Toggle RF transmission ON / OFF (silent 0 output)
//     - KEY4 (E3) : Toggle buzzer beep mute
//     - 6-digit 7-seg : Idle "C1.49.75" (or "rF OFF"), 1.5 s popup on key press
//     - Buzzer (J11)  : 40 ms key confirmation beep (mutable via KEY4)
//     - 4 LEDs        : [0]=PLL Lock, [1]=1 Hz VSync heartbeat, [2]=RF ON, [3]=DS Mode
// =============================================================================

`timescale 1ns / 1ps

module pal_mono_top (
    input  wire       sys_clk,    // 50 MHz crystal oscillator (T8)
    input  wire       sys_rst_n,  // Active-low reset push-button (L3)
    input  wire [3:0] key_n,      // Active-low KEY1..KEY4 (C3, D3, E4, E3)
    output wire [3:0] led,        // Active-high LED0..LED3 (P4, N5, P5, M6)
    output wire [7:0] seg_n,      // Active-low 7-seg segments DIG[7:0]
    output wire [5:0] sel_n,      // Active-low 7-seg digit enables SEL[5:0]
    output wire       buzzer_n,   // Active-low buzzer (J11)
    output wire       rf_out      // Single-pin 49.75 MHz RF output (J2 Pin 3 = K16)
);

    // -------------------------------------------------------------------------
    // Character codes matching seg7_panel.v
    // -------------------------------------------------------------------------
    localparam [5:0] CH_0     = 6'd0;
    localparam [5:0] CH_1     = 6'd1;
    localparam [5:0] CH_2     = 6'd2;
    localparam [5:0] CH_3     = 6'd3;
    localparam [5:0] CH_4     = 6'd4;
    localparam [5:0] CH_5     = 6'd5;
    localparam [5:0] CH_7     = 6'd7;
    localparam [5:0] CH_9     = 6'd9;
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
    localparam [5:0] CH_U     = 6'd22;
    localparam [5:0] CH_DASH  = 6'd23;
    localparam [5:0] CH_BLANK = 6'd31;

    // 1.5 s popup duration @ 99.5 MHz = 149,250,000 cycles
    localparam [27:0] POPUP_CYCLES = 28'd149250000;

    // -------------------------------------------------------------------------
    // 1. 0 ppm Clock Tree (50 MHz -> 99.5 MHz logic / 398 MHz OSERDES2 IOCLK)
    // -------------------------------------------------------------------------
    wire clk_sys;
    wire ioclk;
    wire serdesstrobe;
    wire all_locked;
    wire rst_n;

    pal_rf_clkgen u_clkgen (
        .sys_clk        (sys_clk),
        .sys_rst_n      (sys_rst_n),
        .clk_sys        (clk_sys),
        .ioclk          (ioclk),
        .serdesstrobe   (serdesstrobe),
        .all_locked     (all_locked),
        .sys_rst_sync_n (rst_n)
    );

    // -------------------------------------------------------------------------
    // 2. Front-Panel Console Keys (KEY1..KEY4, 20 ms debounce @ 99.5 MHz)
    // -------------------------------------------------------------------------
    wire [3:0] key_press;

    key_debounce #(
        .NUM_KEYS        (4),
        .DEBOUNCE_CYCLES (1990000)
    ) u_keys (
        .clk       (clk_sys),
        .rst_n     (rst_n),
        .key_n     (key_n),
        .key_state (),
        .key_press (key_press)
    );

    // Console state registers
    reg [1:0]  pattern_sel;    // 0..3 -> PAt-01 .. PAt-04
    reg        ds_mode;        // 0 = pure RF-PWM, 1 = Delta-Sigma dither (default ON)
    reg        rf_en;          // 1 = RF transmit ON (default ON)
    reg        beep_mute;      // 0 = beep enabled (default), 1 = muted

    reg [1:0]  popup_kind;     // 0=PAT, 1=MOD, 2=RF, 3=BEEP
    reg [27:0] popup_cnt;      // Non-zero while showing 1.5 s popup message
    reg        beep_trigger;

    always @(posedge clk_sys) begin
        if (!rst_n) begin
            pattern_sel  <= 2'd0;
            ds_mode      <= 1'b1; // Start in smooth Delta-Sigma dither mode
            rf_en        <= 1'b1; // Start transmitting on reset
            beep_mute    <= 1'b0; // Beep enabled by default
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
                // Only beep when unmuting (if muting, silence immediately)
                beep_trigger <= beep_mute;
            end
        end
    end

    // -------------------------------------------------------------------------
    // 3. Buzzer Key Confirmation Beep (40 ms @ 99.5 MHz)
    // -------------------------------------------------------------------------
    buzzer_beep #(
        .BEEP_CYCLES (3980000)
    ) u_buzzer (
        .clk      (clk_sys),
        .rst_n    (rst_n),
        .trigger  (beep_trigger),
        .mute     (beep_mute),
        .buzzer_n (buzzer_n)
    );

    // -------------------------------------------------------------------------
    // 4. 6-Digit 7-Segment Display Formatter
    //    Idle: "C1.49.75" (Channel 1, 49.75 MHz) or "rF OFF" if RF muted
    //    Popup (1.5 s): "PAt-01".."PAt-04", "dS- On"/"PUn-On", "rF  On"/"rF OFF", "bEEP 1"/"bEEP 0"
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
                2'd1: begin // dS- On  /  PUn-On
                    if (ds_mode) begin
                        d5 = CH_d; d4 = CH_S; d3 = CH_DASH; d2 = CH_BLANK; d1 = CH_O; d0 = CH_n;
                    end else begin
                        d5 = CH_P; d4 = CH_U; d3 = CH_n; d2 = CH_DASH; d1 = CH_O; d0 = CH_n;
                    end
                end
                2'd2: begin // rF  On  /  rF OFF
                    if (rf_en) begin
                        d5 = CH_r; d4 = CH_F; d3 = CH_BLANK; d2 = CH_BLANK; d1 = CH_O; d0 = CH_n;
                    end else begin
                        d5 = CH_r; d4 = CH_F; d3 = CH_BLANK; d2 = CH_O; d1 = CH_F; d0 = CH_F;
                    end
                end
                default: begin // bEEP 1 (sound on) / bEEP 0 (muted)
                    d5 = CH_b; d4 = CH_E; d3 = CH_E; d2 = CH_P; d1 = CH_BLANK;
                    d0 = beep_mute ? CH_0 : CH_1;
                end
            endcase
        end else if (!rf_en) begin
            // Steady "rF OFF" when transmitter is disabled
            d5 = CH_r; d4 = CH_F; d3 = CH_BLANK; d2 = CH_O; d1 = CH_F; d0 = CH_F;
        end else begin
            // Steady "C1.49.75" (Channel 1, 49.75 MHz)
            d5 = CH_C; d4 = CH_1; d3 = CH_4; d2 = CH_9; d1 = CH_7; d0 = CH_5;
            dp_mask = 6'b010100; // DP after '1' (separator) and after '9' (49.75)
        end
    end

    seg7_panel #(
        .DIGIT_CYCLES (99500)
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
    // 5. Strict 625-Line / 50 Hz Interlaced PAL-D Sync & Test Card Pipeline
    // -------------------------------------------------------------------------
    wire        sync_active;
    wire        video_active;
    wire        vsync_pulse;
    wire [12:0] active_x;
    wire [9:0]  frame_y;

    pal_sync_gen u_pal_sync (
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

    pal_testcard_mono u_testcard (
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
    // 6. 6.5 MHz FM Sound Carrier ("Ode to Joy") + Dual-Carrier 1-Bit RF Modulator
    //    + Spartan-6 OSERDES2 (4:1 SDR @ 398.000 Mbps)
    // -------------------------------------------------------------------------
    wire signed [23:0] fm_dev_step;

    pal_audio_melody #(
        .STEP_CYCLES (24875000),
        .GAP_CYCLES  (2487500)
    ) u_audio_melody (
        .clk         (clk_sys),
        .rst_n       (rst_n),
        .fm_dev_step (fm_dev_step)
    );

    wire [3:0] rf_bits;

    rf_am_mod_1bit u_rf_mod (
        .clk         (clk_sys),
        .rst_n       (rst_n),
        .rf_en       (rf_en),
        .ds_mode     (ds_mode),
        .is_sync     (tc_sync),
        .env_amp     (tc_env_amp),
        .fm_dev_step (fm_dev_step),
        .rf_bits     (rf_bits)
    );

    // OSERDES2 shifts D1 -> D2 -> D3 -> D4 at 398.000 Mbps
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
    //    led[0]: Clock tree locked
    //    led[1]: 1 Hz VSync heartbeat (toggles every 25 fields @ 50 Hz)
    //    led[2]: RF transmit enabled
    //    led[3]: Delta-Sigma dither mode active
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
