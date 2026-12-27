// =============================================================================
// Module: pal_testcard_mono
// Project: pin2tv (Milestone 1 — 4-Pattern Monochrome PAL-D Test Card Generator)
// Standard: Strict Verilog-2001 (Spartan-6 ISE 14.7)
// PAL-D Negative AM Envelope Scale (env_amp[7:0], 255 = 100% carrier):
//   - Sync tip   : 100.0% = 8'd255
//   - Blanking   :  75.0% = 8'd191
//   - Black (0%) :  70.0% = 8'd179
//   - White(100%):  12.5% = 8'd32
//   Linear mapping: env = 179 - ((luma * 147) >> 8), where luma in [0..255]
//
// Patterns (pattern_sel):
//   2'd0 (PAt-01): 8-step standard grayscale bars + top/bottom white/black calibration bands
//   2'd1 (PAt-02): Broadcast crosshair grid + aspect-corrected circle & inner diamond
//   2'd2 (PAt-03): Black/white checkerboard (sync stability & sharpness check)
//   2'd3 (PAt-04): Bordered bouncing white box (50 fields/sec live motion test)
// =============================================================================

`timescale 1ns / 1ps

module pal_testcard_mono #(
    parameter integer ACTIVE_PX = 647  // 647 @ 99.5 MHz, 613 @ 94.25 MHz
) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire [1:0]  pattern_sel,
    input  wire        sync_active,
    input  wire        video_active,
    input  wire        vsync_pulse,  // 50 Hz field pulse (updates PAt-04 box motion)
    input  wire [12:0] active_x,     // Horizontal active clock offset
    input  wire [9:0]  frame_y,      // 0 .. 575
    output reg         out_sync,     // Pipeline-aligned sync flag (3-cycle latency)
    output reg  [7:0]  env_amp       // Pipeline-aligned 8-bit AM carrier envelope
);

    localparam [7:0] ENV_SYNC  = 8'd255; // 100.0%
    localparam [7:0] ENV_BLANK = 8'd191; //  75.0%
    localparam [7:0] ENV_BLACK = 8'd179; //  70.0%
    localparam [7:0] ENV_WHITE = 8'd32;  //  12.5%
    localparam [7:0] ENV_GRAY  = 8'd105; // ~41.2% mid-gray

    localparam [9:0] PX_CENTER = ACTIVE_PX / 2;
    localparam [9:0] BAR_W     = ACTIVE_PX / 8;

    // Coarse pixel X coordinate: 0 .. ACTIVE_PX-1 (each pixel = 8 clk_sys cycles)
    wire [9:0] px = active_x[12:3];
    wire [9:0] py = frame_y;

    // -------------------------------------------------------------------------
    // PAt-04: Bouncing white box state (updated at 50 fields/sec)
    // -------------------------------------------------------------------------
    localparam [9:0] BOX_W    = 10'd80;
    localparam [9:0] BOX_H    = 10'd72;
    localparam [9:0] BOX_XMIN = 10'd24;
    localparam [9:0] BOX_XMAX = ACTIVE_PX - 10'd104; // ACTIVE_PX - 24 - 80
    localparam [9:0] BOX_YMIN = 10'd24;
    localparam [9:0] BOX_YMAX = 10'd478; // 550 - 72

    reg [9:0] box_x;
    reg [9:0] box_y;
    reg       box_dx; // 0 = right (+4), 1 = left (-4)
    reg       box_dy; // 0 = down (+4),  1 = up (-4)

    always @(posedge clk) begin
        if (!rst_n) begin
            box_x  <= 10'd120;
            box_y  <= 10'd100;
            box_dx <= 1'b0;
            box_dy <= 1'b0;
        end else if (vsync_pulse) begin
            if (!box_dx) begin
                if (box_x >= BOX_XMAX) begin
                    box_dx <= 1'b1;
                    box_x  <= box_x - 10'd4;
                end else begin
                    box_x  <= box_x + 10'd4;
                end
            end else begin
                if (box_x <= BOX_XMIN) begin
                    box_dx <= 1'b0;
                    box_x  <= box_x + 10'd4;
                end else begin
                    box_x  <= box_x - 10'd4;
                end
            end

            if (!box_dy) begin
                if (box_y >= BOX_YMAX) begin
                    box_dy <= 1'b1;
                    box_y  <= box_y - 10'd4;
                end else begin
                    box_y  <= box_y + 10'd4;
                end
            end else begin
                if (box_y <= BOX_YMIN) begin
                    box_dy <= 1'b0;
                    box_y  <= box_y + 10'd4;
                end else begin
                    box_y  <= box_y - 10'd4;
                end
            end
        end
    end

    // -------------------------------------------------------------------------
    // Pipeline Stage 0: Register coordinate offsets (breaks combinational path into DSP48A1)
    // -------------------------------------------------------------------------
    reg        s0_sync;
    reg        s0_video;
    reg [1:0]  s0_pat;
    reg [9:0]  s0_px;
    reg [9:0]  s0_py;
    reg [2:0]  s0_bar_idx;
    reg [10:0] s0_abs_dx;
    reg [10:0] s0_abs_dy;
    reg        s0_in_box;

    // Signed offsets from screen center (PX_CENTER, 288)
    wire signed [10:0] dx_raw = $signed({1'b0, px}) - $signed({1'b0, PX_CENTER});
    wire signed [10:0] dy_raw = $signed({1'b0, py}) - 11'sd288;
    // Aspect correction for 4:3 TV: scale dx by 1.25 (dx + dx/4)
    wire signed [11:0] dx_scaled = dx_raw + (dx_raw >>> 2);
    wire [10:0] abs_dx = dx_scaled[11] ? (~dx_scaled[10:0] + 11'd1) : dx_scaled[10:0];
    wire [10:0] abs_dy = dy_raw[10]    ? (~dy_raw[10:0]    + 11'd1) : dy_raw[10:0];

    // 8 equal bars across px = 0..ACTIVE_PX-1
    wire [2:0] bar_idx_w =
        (px < (BAR_W * 1)) ? 3'd0 :
        (px < (BAR_W * 2)) ? 3'd1 :
        (px < (BAR_W * 3)) ? 3'd2 :
        (px < (BAR_W * 4)) ? 3'd3 :
        (px < (BAR_W * 5)) ? 3'd4 :
        (px < (BAR_W * 6)) ? 3'd5 :
        (px < (BAR_W * 7)) ? 3'd6 : 3'd7;

    always @(posedge clk) begin
        if (!rst_n) begin
            s0_sync    <= 1'b0;
            s0_video   <= 1'b0;
            s0_pat     <= 2'd0;
            s0_px      <= 10'd0;
            s0_py      <= 10'd0;
            s0_bar_idx <= 3'd0;
            s0_abs_dx  <= 11'd0;
            s0_abs_dy  <= 11'd0;
            s0_in_box  <= 1'b0;
        end else begin
            s0_sync    <= sync_active;
            s0_video   <= video_active;
            s0_pat     <= pattern_sel;
            s0_px      <= px;
            s0_py      <= py;
            s0_bar_idx <= bar_idx_w;
            s0_abs_dx  <= abs_dx;
            s0_abs_dy  <= abs_dy;
            s0_in_box  <= (px >= box_x) && (px < (box_x + BOX_W)) &&
                          (py >= box_y) && (py < (box_y + BOX_H));
        end
    end

    // -------------------------------------------------------------------------
    // Pipeline Stage 1: Compute geometry & pattern helpers (DSP48A1 registered)
    // -------------------------------------------------------------------------
    reg        s1_sync;
    reg        s1_video;
    reg [1:0]  s1_pat;
    reg [9:0]  s1_px;
    reg [9:0]  s1_py;
    reg [2:0]  s1_bar_idx;
    reg [19:0] s1_r2;          // Aspect-corrected radius^2 for PAt-02 circle
    reg [10:0] s1_manhattan;   // |dx_s| + |dy| for PAt-02 diamond
    reg        s1_in_box;

    always @(posedge clk) begin
        if (!rst_n) begin
            s1_sync      <= 1'b0;
            s1_video     <= 1'b0;
            s1_pat       <= 2'd0;
            s1_px        <= 10'd0;
            s1_py        <= 10'd0;
            s1_bar_idx   <= 3'd0;
            s1_r2        <= 20'd0;
            s1_manhattan <= 11'd0;
            s1_in_box    <= 1'b0;
        end else begin
            s1_sync      <= s0_sync;
            s1_video     <= s0_video;
            s1_pat       <= s0_pat;
            s1_px        <= s0_px;
            s1_py        <= s0_py;
            s1_bar_idx   <= s0_bar_idx;
            s1_r2        <= ({9'd0, s0_abs_dx} * {9'd0, s0_abs_dx}) + ({9'd0, s0_abs_dy} * {9'd0, s0_abs_dy});
            s1_manhattan <= s0_abs_dx + s0_abs_dy;
            s1_in_box    <= s0_in_box;
        end
    end

    // -------------------------------------------------------------------------
    // Pipeline Stage 2: Select envelope amplitude per pattern
    // -------------------------------------------------------------------------
    reg [7:0] bar_env;
    always @(*) begin
        // 8-step descending luminance (White -> Black) => ascending AM carrier (32 -> 179)
        case (s1_bar_idx)
            3'd0: bar_env = 8'd32;   // 100.0% White (12.5% carrier)
            3'd1: bar_env = 8'd53;   //  85.7%
            3'd2: bar_env = 8'd74;   //  71.4%
            3'd3: bar_env = 8'd95;   //  57.1%
            3'd4: bar_env = 8'd116;  //  42.9%
            3'd5: bar_env = 8'd137;  //  28.6%
            3'd6: bar_env = 8'd158;  //  14.3%
            3'd7: bar_env = 8'd179;  //   0.0% Black (70.0% carrier)
        endcase
    end

    // Pattern 1: 8-step gray bars + top/bottom white/black calibration border
    wire is_p1_border_white = (s1_py < 10'd16) || (s1_py >= 10'd560) ||
                              (s1_px < 10'd10) || (s1_px >= (ACTIVE_PX - 10'd10));
    wire is_p1_border_black = ((s1_py >= 10'd16 && s1_py < 10'd32) ||
                               (s1_py >= 10'd544 && s1_py < 10'd560));

    // Pattern 2: Broadcast grid + center crosshair + circle (R~196) + inner diamond (D~136)
    wire is_p2_outer   = (s1_px < 10'd8) || (s1_px >= (ACTIVE_PX - 10'd8)) ||
                         (s1_py < 10'd8) || (s1_py >= 10'd568);
    wire is_p2_grid    = (s1_px[5:0] < 6'd3) || (s1_py[5:0] < 6'd3);
    wire is_p2_cross   = ((s1_px >= (PX_CENTER - 10'd2) && s1_px <= (PX_CENTER + 10'd2)) ||
                          (s1_py >= 10'd286 && s1_py <= 10'd290));
    wire is_p2_circle  = (s1_r2 >= 20'd36800) && (s1_r2 <= 20'd40400);
    wire is_p2_diamond = (s1_manhattan >= 11'd134) && (s1_manhattan <= 11'd140);

    // Pattern 3: 64x64 pixel checkerboard
    wire is_p3_white   = s1_px[5] ^ s1_py[5];

    // Pattern 4: Border + bouncing white box
    wire is_p4_border  = (s1_px < 10'd12) || (s1_px >= (ACTIVE_PX - 10'd12)) ||
                         (s1_py < 10'd12) || (s1_py >= 10'd564);

    reg [7:0] vid_env;
    always @(*) begin
        case (s1_pat)
            2'd0: begin // PAt-01: Grayscale bars + calibration bands
                if (is_p1_border_white)      vid_env = ENV_WHITE;
                else if (is_p1_border_black) vid_env = ENV_BLACK;
                else                         vid_env = bar_env;
            end
            2'd1: begin // PAt-02: Broadcast grid + circle + diamond
                if (is_p2_outer || is_p2_cross || is_p2_circle || is_p2_diamond)
                    vid_env = ENV_WHITE;
                else if (is_p2_grid)
                    vid_env = ENV_GRAY;
                else
                    vid_env = ENV_BLACK;
            end
            2'd2: begin // PAt-03: Checkerboard
                vid_env = is_p3_white ? ENV_WHITE : ENV_BLACK;
            end
            default: begin // PAt-04: Bouncing box
                if (is_p4_border || s1_in_box)
                    vid_env = ENV_WHITE;
                else
                    vid_env = ENV_BLACK;
            end
        endcase
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            out_sync <= 1'b0;
            env_amp  <= ENV_BLANK;
        end else begin
            out_sync <= s1_sync;
            if (s1_sync) begin
                env_amp <= ENV_SYNC;
            end else if (s1_video) begin
                env_amp <= vid_env;
            end else begin
                env_amp <= ENV_BLANK;
            end
        end
    end

endmodule
