// =============================================================================
// Module: pal_sync_gen
// Project: pin2tv (Milestone 1 — Strict 625-Line / 50 Hz Interlaced PAL-D Sync)
// Standard: Strict Verilog-2001 (ITU-R BT.470-6 PAL-D/K @ 99.500000 MHz)
// Exact Integer Clock Relations (0 ppm drift):
//   - f_clk     = 99.500000 MHz (T = 10.050251 ns)
//   - Full line = 64.000 us = 6,368 clocks (exact)
//   - Half line = 32.000 us = 3,184 clocks (exact)
//   - Frame     = 625 lines = 1,250 half-lines (hl = 0..1249)
//   - Normal H-sync  = 4.704 us =   468 clocks (0 .. 467)
//   - Back porch     = 5.799 us =   577 clocks (468 .. 1044)
//   - Active video   = 52.00 us = 5,174 clocks (1045 .. 6218)
//   - Front porch    = 1.497 us =   149 clocks (6219 .. 6367)
//   - Equalizing     = 2.352 us =   234 clocks low + 2,950 clocks high
//   - Broad V-sync   = 27.30 us = 2,716 clocks low +   468 clocks serration high
//
// Half-line Frame Structure (ITU-R BT.470-6, hl = 0..1249):
//   Field 1 (Odd):
//     hl    0 ..    4 : 5 broad vertical sync pulses (lines 1, 2, 3a)
//     hl    5 ..    9 : 5 post-equalizing pulses     (lines 3b, 4, 5)
//     hl   10 ..   43 : 17 VBI blanked normal lines  (lines 6 .. 22)
//     hl   44 ..  619 : 288 active video lines       (lines 23 .. 310)
//     hl  620 ..  624 : 5 pre-equalizing pulses      (lines 311, 312, 313a)
//   Field 2 (Even, exact 312.5-line = 625 half-line interlace offset):
//     hl  625 ..  629 : 5 broad vertical sync pulses (lines 313b, 314, 315)
//     hl  630 ..  634 : 5 post-equalizing pulses     (lines 316, 317, 318a)
//     hl  635         : blank half-line (line 318b, no sync)
//     hl  636 ..  669 : 17 VBI blanked normal lines  (lines 319 .. 335)
//     hl  670 .. 1243 : 287 active video lines       (lines 336 .. 622)
//     hl 1244         : blank half-line with H-sync  (line 623a)
//     hl 1245 .. 1249 : 5 pre-equalizing pulses      (lines 623b, 624, 625)
// =============================================================================

`timescale 1ns / 1ps

module pal_sync_gen (
    input  wire        clk,          // 99.500 MHz
    input  wire        rst_n,
    output reg         sync_active,  // 1 = Sync tip level (100% AM carrier)
    output reg         blank_active, // 1 = Blanking level (75% AM carrier, when !sync_active)
    output reg         video_active, // 1 = Active picture window
    output reg         field_odd,    // 0 = Field 1 (odd), 1 = Field 2 (even)
    output reg         vsync_pulse,  // 1-cycle pulse at start of each field (50 Hz)
    output reg  [12:0] active_x,     // 0 .. 5173 horizontal clock offset within active video
    output reg  [9:0]  frame_y,      // 0 .. 575 interlaced vertical line index
    output reg  [10:0] hl_idx,       // 0 .. 1249 current half-line index (for debug/TB)
    output reg  [11:0] h_half_cnt    // 0 .. 3183 current clock within half-line (for debug/TB)
);

    localparam [11:0] HALF_LINE_CLKS = 12'd3184;
    localparam [11:0] HALF_LINE_MAX  = 12'd3183;
    localparam [10:0] FRAME_HL_MAX   = 11'd1249;

    // Pulse widths at 99.500 MHz
    localparam [11:0] HSYNC_CLKS     = 12'd468;   // 4.7035 us
    localparam [11:0] EQ_CLKS        = 12'd234;   // 2.3518 us
    localparam [11:0] BROAD_CLKS     = 12'd2716;  // 27.296 us (leaving 468 clks = 4.704 us serration)

    // Full-line active horizontal boundaries (line_clk = 0 .. 6367)
    localparam [12:0] ACTIVE_START   = 13'd1045;  // 468 (sync) + 577 (back porch)
    localparam [12:0] ACTIVE_END     = 13'd6218;  // 1045 + 5174 - 1 (leaving 149 clks front porch)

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

    // Classify current half-line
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

    // Every normal line begins on an EVEN half-line (hl_cnt[0] == 1'b0)
    assign is_normal_hsync_hl =
        (~is_broad_vsync) && (~is_equalizing) && (hl_cnt[0] == 1'b0);

    assign is_f1_active_hl = (hl_cnt >= 11'd44  && hl_cnt <= 11'd619);
    assign is_f2_active_hl = (hl_cnt >= 11'd670 && hl_cnt <= 11'd1243);
    assign is_active_line  = is_f1_active_hl || is_f2_active_hl;

    // Full-line horizontal clock coordinate (0 .. 6367)
    wire [12:0] h_line_clk;
    assign h_line_clk = hl_cnt[0] ? ({1'b0, h_cnt} + {1'b0, HALF_LINE_CLKS}) : {1'b0, h_cnt};

    // Combinational next-state sync & active window
    wire sync_next;
    wire video_next;

    assign sync_next =
        (is_broad_vsync     && (h_cnt < BROAD_CLKS)) ||
        (is_equalizing      && (h_cnt < EQ_CLKS))    ||
        (is_normal_hsync_hl && (h_cnt < HSYNC_CLKS));

    assign video_next =
        is_active_line && (h_line_clk >= ACTIVE_START) && (h_line_clk <= ACTIVE_END);

    // Compute interlaced frame_y (0 .. 575):
    //   Field 1: line_in_field = (hl_cnt - 44) >> 1 (0..287) -> even frame_y = 2*line_in_field
    //   Field 2: line_in_field = (hl_cnt - 670) >> 1 (0..286) -> odd frame_y = 2*line_in_field + 1
    wire [10:0] f1_hl_off = hl_cnt - 11'd44;
    wire [10:0] f2_hl_off = hl_cnt - 11'd670;
    wire [9:0]  frame_y_next;

    assign frame_y_next = is_f1_active_hl ? {f1_hl_off[9:1], 1'b0} :
                          is_f2_active_hl ? {f2_hl_off[9:1], 1'b1} :
                                            10'd0;

    // Registered outputs for clean timing at 99.5 MHz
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
            active_x     <= video_next ? (h_line_clk - ACTIVE_START) : 13'd0;
            frame_y      <= frame_y_next;
            hl_idx       <= hl_cnt;
            h_half_cnt   <= h_cnt;
        end
    end

endmodule
