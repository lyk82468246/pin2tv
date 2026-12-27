// =============================================================================
// Module: pal_sync_gen
// Project: pin2tv (Strict 625-Line / 50 Hz Interlaced PAL-D Sync Generator)
// Standard: Strict Verilog-2001 (ITU-R BT.470-6 PAL-D/K, Parameterized Clock)
// Exact Integer Clock Presets (0 ppm drift):
//   - 99.500 MHz (defaults, pal_mono):
//       HALF_LINE_CLKS=3184 (6368/line), HSYNC=468, EQ=234, BROAD=2716,
//       ACTIVE_START=1045, ACTIVE_END=6218 (5174 active clks = 52.00 us)
//   - 94.250 MHz (pal_uhf):
//       HALF_LINE_CLKS=3016 (6032/line), HSYNC=443, EQ=221, BROAD=2573,
//       ACTIVE_START=990,  ACTIVE_END=5890 (4901 active clks = 52.00 us)
// =============================================================================

`timescale 1ns / 1ps

module pal_sync_gen #(
    parameter integer HALF_LINE_CLKS = 3184,
    parameter integer HSYNC_CLKS     = 468,
    parameter integer EQ_CLKS        = 234,
    parameter integer BROAD_CLKS     = 2716,
    parameter integer ACTIVE_START   = 1045,
    parameter integer ACTIVE_END     = 6218
) (
    input  wire        clk,
    input  wire        rst_n,
    output reg         sync_active,  // 1 = Sync tip level (100% AM carrier)
    output reg         blank_active, // 1 = Blanking level (75% AM carrier, when !sync_active)
    output reg         video_active, // 1 = Active picture window
    output reg         field_odd,    // 0 = Field 1 (odd), 1 = Field 2 (even)
    output reg         vsync_pulse,  // 1-cycle pulse at start of each field (50 Hz)
    output reg  [12:0] active_x,     // Horizontal clock offset within active video
    output reg  [9:0]  frame_y,      // 0 .. 575 interlaced vertical line index
    output reg  [10:0] hl_idx,       // 0 .. 1249 current half-line index (for debug/TB)
    output reg  [11:0] h_half_cnt    // 0 .. HALF_LINE_CLKS-1 clock within half-line
);

    localparam [11:0] HL_CLKS_12    = HALF_LINE_CLKS;
    localparam [11:0] HALF_LINE_MAX = HALF_LINE_CLKS - 1;
    localparam [10:0] FRAME_HL_MAX  = 11'd1249;

    localparam [11:0] HSYNC_12      = HSYNC_CLKS;
    localparam [11:0] EQ_12         = EQ_CLKS;
    localparam [11:0] BROAD_12      = BROAD_CLKS;
    localparam [12:0] ACT_START_13  = ACTIVE_START;
    localparam [12:0] ACT_END_13    = ACTIVE_END;

    // Half-line & clock counters
    reg [11:0] h_cnt;
    reg [10:0] hl_cnt;

    always @(posedge clk) begin
        if (!rst_n) begin
            h_cnt  <= 12'd0;
            hl_cnt <= 11'd0;
        end else if (h_cnt == HALF_LINE_MAX) begin
            h_cnt <= 12'd0;
            if (hl_cnt == FRAME_HL_MAX) begin
                hl_cnt <= 11'd0;
            end else begin
                hl_cnt <= hl_cnt + 11'd1;
            end
        end else begin
            h_cnt <= h_cnt + 12'd1;
        end
    end

    // Classify current half-line (strict ITU-R BT.470-6 625-line interlaced)
    wire is_broad_vsync;
    wire is_equalizing;
    wire is_normal_hsync_hl;
    wire is_f1_active_hl;
    wire is_f2_active_hl;
    wire is_active_line;

    assign is_broad_vsync =
        (hl_cnt <= 11'd4) ||
        (hl_cnt >= 11'd625 && hl_cnt <= 11'd629);

    assign is_equalizing =
        (hl_cnt >= 11'd5   && hl_cnt <= 11'd9)   ||
        (hl_cnt >= 11'd620 && hl_cnt <= 11'd624) ||
        (hl_cnt >= 11'd630 && hl_cnt <= 11'd634) ||
        (hl_cnt >= 11'd1245);

    assign is_normal_hsync_hl =
        (~is_broad_vsync) && (~is_equalizing) && (hl_cnt[0] == 1'b0);

    assign is_f1_active_hl = (hl_cnt >= 11'd44  && hl_cnt <= 11'd619);
    assign is_f2_active_hl = (hl_cnt >= 11'd670 && hl_cnt <= 11'd1243);
    assign is_active_line  = is_f1_active_hl || is_f2_active_hl;

    // Full-line horizontal clock coordinate (0 .. 2*HALF_LINE_CLKS - 1)
    wire [12:0] h_line_clk;
    assign h_line_clk = hl_cnt[0] ? ({1'b0, h_cnt} + {1'b0, HL_CLKS_12}) : {1'b0, h_cnt};

    wire sync_next;
    wire video_next;

    assign sync_next =
        (is_broad_vsync     && (h_cnt < BROAD_12)) ||
        (is_equalizing      && (h_cnt < EQ_12))    ||
        (is_normal_hsync_hl && (h_cnt < HSYNC_12));

    assign video_next =
        is_active_line && (h_line_clk >= ACT_START_13) && (h_line_clk <= ACT_END_13);

    wire [10:0] f1_hl_off = hl_cnt - 11'd44;
    wire [10:0] f2_hl_off = hl_cnt - 11'd670;
    wire [9:0]  frame_y_next;

    assign frame_y_next = is_f1_active_hl ? {f1_hl_off[9:1], 1'b0} :
                          is_f2_active_hl ? {f2_hl_off[9:1], 1'b1} :
                                            10'd0;

    always @(posedge clk) begin
        if (!rst_n) begin
            sync_active  <= 1'b0;
            blank_active <= 1'b1;
            video_active <= 1'b0;
            field_odd    <= 1'b0;
            vsync_pulse  <= 1'b0;
            active_x     <= 13'd0;
            frame_y      <= 10'd0;
            hl_idx       <= 11'd0;
            h_half_cnt   <= 12'd0;
        end else begin
            sync_active  <= sync_next;
            video_active <= video_next;
            blank_active <= (~sync_next) & (~video_next);
            field_odd    <= (hl_cnt >= 11'd625);
            vsync_pulse  <= (h_cnt == 12'd0) && ((hl_cnt == 11'd0) || (hl_cnt == 11'd625));
            active_x     <= video_next ? (h_line_clk - ACT_START_13) : 13'd0;
            frame_y      <= frame_y_next;
            hl_idx       <= hl_cnt;
            h_half_cnt   <= h_cnt;
        end
    end

endmodule
