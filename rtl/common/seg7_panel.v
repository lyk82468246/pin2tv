// =============================================================================
// Module: seg7_panel
// Project: pin2tv (Milestone 1 — AX309 6-Digit Common-Anode 7-Segment Panel)
// Standard: Strict Verilog-2001 (Spartan-6 ISE 14.7)
// Hardware Verified (docs/AX309_UG.pdf pp. 25-27):
//   - Common-anode 6-digit display with PNP 9012 digit drivers
//   - sel_n[5:0]: active-low digit enable; sel_n[5] = leftmost, sel_n[0] = rightmost
//   - seg_n[7:0]: active-low segments; [0]=A, [1]=B, [2]=C, [3]=D, [4]=E, [5]=F, [6]=G, [7]=DP
//   - Default DIGIT_CYCLES = 99,500 (~1.0 ms/digit @ 99.5 MHz => ~166 Hz refresh)
// =============================================================================

`timescale 1ns / 1ps

module seg7_panel #(
    parameter DIGIT_CYCLES = 99500
) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire [5:0]  char5,    // Leftmost digit (SEL[5])
    input  wire [5:0]  char4,    // SEL[4]
    input  wire [5:0]  char3,    // SEL[3]
    input  wire [5:0]  char2,    // SEL[2]
    input  wire [5:0]  char1,    // SEL[1]
    input  wire [5:0]  char0,    // Rightmost digit (SEL[0])
    input  wire [5:0]  dp_mask,  // Active-high decimal point enable per digit [5:0]
    output reg  [7:0]  seg_n,    // Active-low {DP, G, F, E, D, C, B, A}
    output reg  [5:0]  sel_n     // Active-low digit select [5:0]
);

    // Character code table (keep synchronized with top-level OSD encoder)
    localparam [5:0] CH_0     = 6'd0;
    localparam [5:0] CH_1     = 6'd1;
    localparam [5:0] CH_2     = 6'd2;
    localparam [5:0] CH_3     = 6'd3;
    localparam [5:0] CH_4     = 6'd4;
    localparam [5:0] CH_5     = 6'd5;
    localparam [5:0] CH_6     = 6'd6;
    localparam [5:0] CH_7     = 6'd7;
    localparam [5:0] CH_8     = 6'd8;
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
    localparam [5:0] CH_H     = 6'd24;
    localparam [5:0] CH_BLANK = 6'd31;

    localparam [17:0] SCAN_MAX = DIGIT_CYCLES - 1;

    reg [17:0] scan_cnt;
    reg [2:0]  digit_idx;

    always @(posedge clk) begin
        if (!rst_n) begin
            scan_cnt  <= 18'd0;
            digit_idx <= 3'd0;
        end else if (scan_cnt == SCAN_MAX) begin
            scan_cnt <= 18'd0;
            if (digit_idx == 3'd5) begin
                digit_idx <= 3'd0;
            end else begin
                digit_idx <= digit_idx + 3'd1;
            end
        end else begin
            scan_cnt <= scan_cnt + 18'd1;
        end
    end

    // Select active character and DP for current scan index
    reg [5:0] cur_char;
    reg       cur_dp;
    reg [5:0] sel_n_next;

    always @(*) begin
        case (digit_idx)
            3'd0: begin cur_char = char0; cur_dp = dp_mask[0]; sel_n_next = 6'b111110; end
            3'd1: begin cur_char = char1; cur_dp = dp_mask[1]; sel_n_next = 6'b111101; end
            3'd2: begin cur_char = char2; cur_dp = dp_mask[2]; sel_n_next = 6'b111011; end
            3'd3: begin cur_char = char3; cur_dp = dp_mask[3]; sel_n_next = 6'b110111; end
            3'd4: begin cur_char = char4; cur_dp = dp_mask[4]; sel_n_next = 6'b101111; end
            3'd5: begin cur_char = char5; cur_dp = dp_mask[5]; sel_n_next = 6'b011111; end
            default: begin cur_char = CH_BLANK; cur_dp = 1'b0; sel_n_next = 6'b111111; end
        endcase
    end

    // Active-high segment map: bit 6=G, 5=F, 4=E, 3=D, 2=C, 1=B, 0=A
    reg [6:0] seg_on;

    always @(*) begin
        case (cur_char)
            CH_0, CH_O: seg_on = 7'b0111111;
            CH_1:       seg_on = 7'b0000110;
            CH_2:       seg_on = 7'b1011011;
            CH_3:       seg_on = 7'b1001111;
            CH_4:       seg_on = 7'b1100110;
            CH_5, CH_S: seg_on = 7'b1101101;
            CH_6:       seg_on = 7'b1111101;
            CH_7:       seg_on = 7'b0000111;
            CH_8:       seg_on = 7'b1111111;
            CH_9:       seg_on = 7'b1101111;
            CH_A:       seg_on = 7'b1110111;
            CH_b:       seg_on = 7'b1111100;
            CH_C:       seg_on = 7'b0111001;
            CH_d:       seg_on = 7'b1011110;
            CH_E:       seg_on = 7'b1111001;
            CH_F:       seg_on = 7'b1110001;
            CH_n:       seg_on = 7'b1010100;
            CH_P:       seg_on = 7'b1110011;
            CH_r:       seg_on = 7'b1010000;
            CH_t:       seg_on = 7'b1111000;
            CH_U:       seg_on = 7'b0111110;
            CH_DASH:    seg_on = 7'b1000000;
            CH_H:       seg_on = 7'b1110110;
            default:    seg_on = 7'b0000000;
        endcase
    end

    // Registered outputs to prevent ghosting across digit transitions
    always @(posedge clk) begin
        if (!rst_n) begin
            sel_n <= 6'b111111;
            seg_n <= 8'b11111111;
        end else begin
            sel_n <= sel_n_next;
            seg_n <= {~cur_dp, ~seg_on};
        end
    end

endmodule
