// =============================================================================
// Module: rf_am_mod_1bit
// Project: pin2tv (Milestone 1 — Dual-Mode 1-Bit 49.75 MHz AM RF Modulator)
// Standard: Strict Verilog-2001 (Spartan-6 ISE 14.7)
// Architecture:
//   - Clocked at 99.500 MHz (2 cycles per 49.750 MHz carrier period)
//   - Outputs 4-bit serial words rf_bits[3:0] -> OSERDES2 (D1=rf_bits[0] first)
//   - Effective RF sample rate = 398.000 Mbps = 8 slots per 49.75 MHz period:
//       k=0 ( 0.0% duty): 0000_0000 -> fundamental amplitude   0.0% (  0 / 255)
//       k=1 (12.5% duty): 0100_0000 -> fundamental amplitude  38.3% ( 98 / 255)
//       k=2 (25.0% duty): 0110_0000 -> fundamental amplitude  70.7% (180 / 255)
//       k=3 (37.5% duty): 0111_0000 -> fundamental amplitude  92.4% (236 / 255)
//       k=4 (50.0% duty): 1111_0000 -> fundamental amplitude 100.0% (255 / 255)
//   - Modes:
//       ds_mode = 0: Pure 5-level RF-PWM lookup (simplest, deterministic)
//       ds_mode = 1: 1st-order error-diffusion Delta-Sigma dithering across
//                    49.75 MHz carrier cycles for smooth continuous grayscales
//                    (sync tips ALWAYS locked to k=4 with error reset to 0!)
//   - RF mute: rf_en = 0 forces constant 4'b0000 (zero RF emission).
// =============================================================================

`timescale 1ns / 1ps

module rf_am_mod_1bit (
    input  wire       clk,       // 99.500 MHz (2 cycles per 49.75 MHz period)
    input  wire       rst_n,
    input  wire       rf_en,     // 1 = transmit enabled, 0 = silent (4'b0000)
    input  wire       ds_mode,   // 0 = pure RF-PWM, 1 = 1st-order Delta-Sigma dither
    input  wire       is_sync,   // 1 = sync tip (hard-locked to k=4, no dither)
    input  wire [7:0] env_amp,   // Desired 49.75 MHz carrier envelope (0..255)
    output reg  [3:0] rf_bits    // 4-bit word to OSERDES2 (bit 0 shifts out first)
);

    // Physical 49.75 MHz fundamental levels (normalized to 255 = sin(pi/2))
    localparam signed [9:0] Q_LVL_0 = 10'sd0;
    localparam signed [9:0] Q_LVL_1 = 10'sd98;
    localparam signed [9:0] Q_LVL_2 = 10'sd180;
    localparam signed [9:0] Q_LVL_3 = 10'sd236;
    localparam signed [9:0] Q_LVL_4 = 10'sd255;

    // Nearest-level decision thresholds (midpoints between adjacent Q_LVL)
    localparam signed [9:0] TH_01   = 10'sd49;
    localparam signed [9:0] TH_12   = 10'sd139;
    localparam signed [9:0] TH_23   = 10'sd208;
    localparam signed [9:0] TH_34   = 10'sd245;

    reg               half_phase; // 0 = first 4 slots (pulse half), 1 = second 4 slots (0000)
    reg signed [9:0]  err_acc;    // 1st-order Delta-Sigma error accumulator

    wire signed [9:0] target_val = $signed({2'b00, env_amp}) + (ds_mode ? err_acc : 10'sd0);

    reg [2:0]         q_idx;
    reg signed [9:0]  q_val;
    reg [3:0]         first_half_bits;

    always @(*) begin
        if (is_sync) begin
            q_idx = 3'd4;
            q_val = Q_LVL_4;
        end else if (target_val < TH_01) begin
            q_idx = 3'd0;
            q_val = Q_LVL_0;
        end else if (target_val < TH_12) begin
            q_idx = 3'd1;
            q_val = Q_LVL_1;
        end else if (target_val < TH_23) begin
            q_idx = 3'd2;
            q_val = Q_LVL_2;
        end else if (target_val < TH_34) begin
            q_idx = 3'd3;
            q_val = Q_LVL_3;
        end else begin
            q_idx = 3'd4;
            q_val = Q_LVL_4;
        end

        // Centered pulse patterns in first half-period (bit 0 = slot 0, bit 3 = slot 3)
        // Second half-period (slots 4..7) is always 4'b0000.
        case (q_idx)
            3'd0:    first_half_bits = 4'b0000;
            3'd1:    first_half_bits = 4'b0010; // slot 1 high (12.5% duty)
            3'd2:    first_half_bits = 4'b0110; // slots 1,2 high (25.0% duty, exact phase match)
            3'd3:    first_half_bits = 4'b0111; // slots 0,1,2 high (37.5% duty)
            default: first_half_bits = 4'b1111; // slots 0,1,2,3 high (50.0% duty)
        endcase
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            half_phase <= 1'b0;
            err_acc    <= 10'sd0;
            rf_bits    <= 4'b0000;
        end else begin
            half_phase <= ~half_phase;

            if (!rf_en) begin
                rf_bits <= 4'b0000;
                err_acc <= 10'sd0;
            end else if (!half_phase) begin
                // First half of 49.75 MHz carrier period: emit quantized pulse & update error
                rf_bits <= first_half_bits;
                if (is_sync || !ds_mode) begin
                    err_acc <= 10'sd0;
                end else begin
                    err_acc <= target_val - q_val;
                end
            end else begin
                // Second half of 49.75 MHz carrier period: always low (slots 4..7 = 0000)
                rf_bits <= 4'b0000;
                if (is_sync || !ds_mode) begin
                    err_acc <= 10'sd0;
                end
            end
        end
    end

endmodule
