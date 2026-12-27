// =============================================================================
// Module: pal_audio_melody
// Project: pin2tv (Milestone 1+ — 6.5 MHz FM Sound Carrier: "Ode to Joy")
// Standard: Strict Verilog-2001 (Spartan-6 ISE 14.7)
// Description:
//   Synthesizes Beethoven's "Ode to Joy" (2 phrases, 64 eighth-note steps in C5..G5)
//   as a clean sine-wave audio signal with crisp note articulation gaps, and converts
//   it into a signed 24-bit FM phase-step offset for the 398 MHz 56.25 MHz sound NCO.
//   Peak FM deviation: ~ +/-35 kHz (standard PAL-D/K broadcast max = +/-50 kHz).
//     1 kHz @ 398 MHz (32-bit NCO) = 10,791.37 counts
//     35 kHz peak = 377,698 counts => sine LUT [-127..+127] * 2974 (~377,698)
// =============================================================================

`timescale 1ns / 1ps

module pal_audio_melody #(
    // Eighth-note duration @ 99.5 MHz: 0.25 s = 24,875,000 cycles (120 BPM)
    parameter STEP_CYCLES = 24875000,
    // Articulation silence gap at end of non-tied notes: 25 ms = 2,487,500 cycles
    parameter GAP_CYCLES  = 2487500
) (
    input  wire               clk,         // 99.500 MHz
    input  wire               rst_n,
    output reg  signed [23:0] fm_dev_step  // Signed phase-step offset for 398 MHz NCO
);

    // Note pitch codes
    localparam [2:0] NOTE_REST = 3'd0;
    localparam [2:0] NOTE_C5   = 3'd1; // 523.25 Hz
    localparam [2:0] NOTE_D5   = 3'd2; // 587.33 Hz
    localparam [2:0] NOTE_E5   = 3'd3; // 659.25 Hz
    localparam [2:0] NOTE_F5   = 3'd4; // 698.46 Hz
    localparam [2:0] NOTE_G5   = 3'd5; // 783.99 Hz

    // Audio NCO increments @ 99.500 MHz (32-bit phase accumulator: freq * 2^32 / 99.5e6)
    localparam [31:0] INC_C5 = 32'd22586; // 523.25 Hz
    localparam [31:0] INC_D5 = 32'd25352; // 587.33 Hz
    localparam [31:0] INC_E5 = 32'd28457; // 659.25 Hz
    localparam [31:0] INC_F5 = 32'd30149; // 698.46 Hz
    localparam [31:0] INC_G5 = 32'd33841; // 783.99 Hz

    localparam [24:0] STEP_MAX = STEP_CYCLES - 1;
    localparam [24:0] GAP_TH   = STEP_CYCLES - GAP_CYCLES;

    // -------------------------------------------------------------------------
    // 64-step Eighth-Note Sequencer (Ode to Joy, 16 bars @ 120 BPM = 16 s loop)
    // -------------------------------------------------------------------------
    reg [24:0] step_cnt;
    reg [5:0]  step_idx;

    always @(posedge clk) begin
        if (!rst_n) begin
            step_cnt <= 25'd0;
            step_idx <= 6'd0;
        end else if (step_cnt == STEP_MAX) begin
            step_cnt <= 25'd0;
            step_idx <= step_idx + 6'd1; // wraps 63 -> 0 automatically
        end else begin
            step_cnt <= step_cnt + 25'd1;
        end
    end

    // Score ROM: {tie_to_next, note[2:0]}
    // tie_to_next=1 holds the note seamlessly into the next eighth-note slot
    reg [3:0] score_entry;
    always @(*) begin
        case (step_idx)
            // Phrase 1: E E F G | G F E D | C C D E | E. D/2 D-
            6'd0:  score_entry = {1'b1, NOTE_E5}; 6'd1:  score_entry = {1'b0, NOTE_E5}; // E (quarter)
            6'd2:  score_entry = {1'b1, NOTE_E5}; 6'd3:  score_entry = {1'b0, NOTE_E5}; // E
            6'd4:  score_entry = {1'b1, NOTE_F5}; 6'd5:  score_entry = {1'b0, NOTE_F5}; // F
            6'd6:  score_entry = {1'b1, NOTE_G5}; 6'd7:  score_entry = {1'b0, NOTE_G5}; // G

            6'd8:  score_entry = {1'b1, NOTE_G5}; 6'd9:  score_entry = {1'b0, NOTE_G5}; // G
            6'd10: score_entry = {1'b1, NOTE_F5}; 6'd11: score_entry = {1'b0, NOTE_F5}; // F
            6'd12: score_entry = {1'b1, NOTE_E5}; 6'd13: score_entry = {1'b0, NOTE_E5}; // E
            6'd14: score_entry = {1'b1, NOTE_D5}; 6'd15: score_entry = {1'b0, NOTE_D5}; // D

            6'd16: score_entry = {1'b1, NOTE_C5}; 6'd17: score_entry = {1'b0, NOTE_C5}; // C
            6'd18: score_entry = {1'b1, NOTE_C5}; 6'd19: score_entry = {1'b0, NOTE_C5}; // C
            6'd20: score_entry = {1'b1, NOTE_D5}; 6'd21: score_entry = {1'b0, NOTE_D5}; // D
            6'd22: score_entry = {1'b1, NOTE_E5}; 6'd23: score_entry = {1'b0, NOTE_E5}; // E

            6'd24: score_entry = {1'b1, NOTE_E5}; 6'd25: score_entry = {1'b1, NOTE_E5}; // E. (dotted quarter)
            6'd26: score_entry = {1'b0, NOTE_E5};
            6'd27: score_entry = {1'b0, NOTE_D5};                                      // D (eighth)
            6'd28: score_entry = {1'b1, NOTE_D5}; 6'd29: score_entry = {1'b1, NOTE_D5}; // D- (half)
            6'd30: score_entry = {1'b1, NOTE_D5}; 6'd31: score_entry = {1'b0, NOTE_D5};

            // Phrase 2: E E F G | G F E D | C C D E | D. C/2 C-
            6'd32: score_entry = {1'b1, NOTE_E5}; 6'd33: score_entry = {1'b0, NOTE_E5}; // E
            6'd34: score_entry = {1'b1, NOTE_E5}; 6'd35: score_entry = {1'b0, NOTE_E5}; // E
            6'd36: score_entry = {1'b1, NOTE_F5}; 6'd37: score_entry = {1'b0, NOTE_F5}; // F
            6'd38: score_entry = {1'b1, NOTE_G5}; 6'd39: score_entry = {1'b0, NOTE_G5}; // G

            6'd40: score_entry = {1'b1, NOTE_G5}; 6'd41: score_entry = {1'b0, NOTE_G5}; // G
            6'd42: score_entry = {1'b1, NOTE_F5}; 6'd43: score_entry = {1'b0, NOTE_F5}; // F
            6'd44: score_entry = {1'b1, NOTE_E5}; 6'd45: score_entry = {1'b0, NOTE_E5}; // E
            6'd46: score_entry = {1'b1, NOTE_D5}; 6'd47: score_entry = {1'b0, NOTE_D5}; // D

            6'd48: score_entry = {1'b1, NOTE_C5}; 6'd49: score_entry = {1'b0, NOTE_C5}; // C
            6'd50: score_entry = {1'b1, NOTE_C5}; 6'd51: score_entry = {1'b0, NOTE_C5}; // C
            6'd52: score_entry = {1'b1, NOTE_D5}; 6'd53: score_entry = {1'b0, NOTE_D5}; // D
            6'd54: score_entry = {1'b1, NOTE_E5}; 6'd55: score_entry = {1'b0, NOTE_E5}; // E

            6'd56: score_entry = {1'b1, NOTE_D5}; 6'd57: score_entry = {1'b1, NOTE_D5}; // D. (dotted quarter)
            6'd58: score_entry = {1'b0, NOTE_D5};
            6'd59: score_entry = {1'b0, NOTE_C5};                                      // C (eighth)
            6'd60: score_entry = {1'b1, NOTE_C5}; 6'd61: score_entry = {1'b1, NOTE_C5}; // C- (half)
            6'd62: score_entry = {1'b1, NOTE_C5}; 6'd63: score_entry = {1'b0, NOTE_C5};
            default: score_entry = {1'b0, NOTE_REST};
        endcase
    end

    wire       note_tie  = score_entry[3];
    wire [2:0] note_code = score_entry[2:0];
    wire       in_gap    = (!note_tie) && (step_cnt >= GAP_TH);

    reg [31:0] audio_inc;
    always @(*) begin
        case (note_code)
            NOTE_C5: audio_inc = INC_C5;
            NOTE_D5: audio_inc = INC_D5;
            NOTE_E5: audio_inc = INC_E5;
            NOTE_F5: audio_inc = INC_F5;
            NOTE_G5: audio_inc = INC_G5;
            default: audio_inc = 32'd0;
        endcase
    end

    // -------------------------------------------------------------------------
    // Audio Sine NCO (64-entry LUT, quarter-wave symmetry -> tiny LUT footprint)
    // -------------------------------------------------------------------------
    reg [31:0] audio_phase;
    always @(posedge clk) begin
        if (!rst_n) begin
            audio_phase <= 32'd0;
        end else if (note_code == NOTE_REST) begin
            audio_phase <= 32'd0;
        end else begin
            audio_phase <= audio_phase + audio_inc;
        end
    end

    // 64-point sine table (phase[31:26]), quarter-wave folded to 16 entries [0..127]
    wire [5:0] sin_idx  = audio_phase[31:26];
    wire       sin_neg  = sin_idx[5];
    wire [3:0] q_addr   = sin_idx[4] ? (~sin_idx[3:0]) : sin_idx[3:0];

    reg [6:0] q_mag;
    always @(*) begin
        case (q_addr)
            4'd0:  q_mag = 7'd6;
            4'd1:  q_mag = 7'd19;
            4'd2:  q_mag = 7'd31;
            4'd3:  q_mag = 7'd43;
            4'd4:  q_mag = 7'd55;
            4'd5:  q_mag = 7'd66;
            4'd6:  q_mag = 7'd76;
            4'd7:  q_mag = 7'd85;
            4'd8:  q_mag = 7'd94;
            4'd9:  q_mag = 7'd102;
            4'd10: q_mag = 7'd109;
            4'd11: q_mag = 7'd115;
            4'd12: q_mag = 7'd119;
            4'd13: q_mag = 7'd123;
            4'd14: q_mag = 7'd126;
            default: q_mag = 7'd127;
        endcase
    end

    wire signed [8:0] sin_sample = (in_gap || note_code == NOTE_REST) ? 9'sd0 :
                                   (sin_neg ? -$signed({2'b00, q_mag}) : $signed({2'b00, q_mag}));

    // Scale [-127 .. +127] by 3072 (= 2048 + 1024, shift-add, 0 DSPs!)
    // Peak FM deviation = 127 * 3072 = 390,144 counts => +/-36.15 kHz @ 398 MHz!
    wire signed [23:0] scaled_dev = ({{15{sin_sample[8]}}, sin_sample} <<< 11) +
                                    ({{15{sin_sample[8]}}, sin_sample} <<< 10);

    always @(posedge clk) begin
        if (!rst_n) begin
            fm_dev_step <= 24'sd0;
        end else begin
            fm_dev_step <= scaled_dev;
        end
    end

endmodule
