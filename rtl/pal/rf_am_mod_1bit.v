// =============================================================================
// Module: rf_am_mod_1bit
// Project: pin2tv (Milestone 1+ — Dual-Carrier 1-Bit RF Modulator:
//                  49.750 MHz PAL-D Vision AM + 56.250 MHz (+6.5 MHz) FM Audio)
// Standard: Strict Verilog-2001 (Spartan-6 ISE 14.7)
// Architecture (398.000 Mbps = 4 parallel samples/cycle @ 99.500 MHz):
//   - ds_mode = 1 (Default — Bandpass Delta-Sigma Video + 6.5 MHz FM Audio):
//       Synthesizes s[n] = Av(t)*cos(2*pi*49.75M*t) + Aa*cos(2*pi*56.25M*t + phi_fm)
//       Quantized via unconditionally stable 4-lane parallel Bandpass Delta-Sigma:
//         NTF(z) = 1 + z^-4  (exact spectral null at fs/8 = 49.750 MHz!)
//         Each lane l in {0..3} updates independently:
//           u[l]      = x[l] + e[l]
//           bit[l]    = (u[l] >= 0) ? 1'b1 : 1'b0   (Q = +512 / -512)
//           e_next[l] = (bit[l] ? +512 : -512) - u[l]
//       Vision sync peak Av = 334 (0.652*Q), Audio carrier Aa = 96 (0.188*Q, ~-11 dB)
//       Peak sum = 430 < 512 => strictly bounded |e[l]| <= 512, 0 DSP48A1s!
//   - ds_mode = 0 (Pure 5-level 49.75 MHz RF-PWM, Video-only comparison mode):
//       Classic deterministic 8-slot PWM lookup (0% / 12.5% / 25% / 37.5% / 50%).
//   - rf_en = 0: Forces constant 4'b0000 (zero RF emission).
// =============================================================================

`timescale 1ns / 1ps

module rf_am_mod_1bit (
    input  wire               clk,          // 99.500 MHz (4 RF bits/cycle = 398 Mbps)
    input  wire               rst_n,
    input  wire               rf_en,        // 1 = transmit enabled, 0 = silent (4'b0000)
    input  wire               ds_mode,      // 1 = Bandpass DSM (Video+Audio), 0 = Pure RF-PWM
    input  wire               is_sync,      // 1 = sync tip (100% vision amplitude)
    input  wire [7:0]         env_amp,      // Vision AM envelope (0..255; Sync=255, Blank=191, Black=179, White=32)
    input  wire signed [23:0] fm_dev_step,  // Signed FM phase-step offset for 56.25 MHz sound NCO
    output reg  [3:0]         rf_bits       // 4-bit word to OSERDES2 (bit 0 = D1 shifts out first)
);

    // -------------------------------------------------------------------------
    // 56.250 MHz Audio FM Carrier NCO (398.000 MHz sample rate, 4 lanes/clock)
    //   Nominal step = (56.25 / 398.0) * 2^32 = 607,014,686.5 -> 32'd607014687
    //   Exact frequency = 56,250,000.044 Hz (< 0.001 ppm error)
    // -------------------------------------------------------------------------
    localparam [31:0] AUDIO_STEP_NOM = 32'd607014687;

    wire [31:0] fm_step   = AUDIO_STEP_NOM + {{8{fm_dev_step[23]}}, fm_dev_step};
    wire [31:0] fm_step_2 = {fm_step[30:0], 1'b0};
    wire [31:0] fm_step_3 = fm_step_2 + fm_step;
    wire [31:0] fm_step_4 = {fm_step[29:0], 2'b00};

    reg [31:0] audio_nco;

    // -------------------------------------------------------------------------
    // Pipeline Stage 1: Compute 4 parallel vision & audio samples (registered)
    // -------------------------------------------------------------------------
    reg        half_phase;  // 0 = slots 0..3, 1 = slots 4..7 of 49.75 MHz carrier
    reg        p1_rf_en;
    reg        p1_ds_mode;
    reg [3:0]  p1_pwm_bits;

    reg signed [11:0] p1_x0, p1_x1, p1_x2, p1_x3;

    // Vision amplitude Av = 1.3125 * env (Sync=255 -> 334, White=32 -> 42)
    wire [7:0]  eff_env = is_sync ? 8'd255 : env_amp;
    wire [9:0]  av_full = {2'b00, eff_env} + {4'b0000, eff_env[7:2]} + {6'b000000, eff_env[7:4]};
    // av_0707 = av_full * 0.703125 (~cos(45 deg) = 0.7071)
    wire [9:0]  av_0707 = {1'b0, av_full[9:1]} + {3'b000, av_full[9:3]} +
                          {4'b0000, av_full[9:4]} + {6'b000000, av_full[9:6]};

    wire signed [11:0] av_pos  = $signed({2'b00, av_full});
    wire signed [11:0] av_neg  = -$signed({2'b00, av_full});
    wire signed [11:0] avd_pos = $signed({2'b00, av_0707});
    wire signed [11:0] avd_neg = -$signed({2'b00, av_0707});

    // Vision cos(2*pi*n/8) for slots 0..3 (half_phase=0) and slots 4..7 (half_phase=1)
    wire signed [11:0] v0 = half_phase ? av_neg  : av_pos;
    wire signed [11:0] v1 = half_phase ? avd_neg : avd_pos;
    wire signed [11:0] v2 = 12'sd0;
    wire signed [11:0] v3 = half_phase ? avd_pos : avd_neg;

    // 4 parallel audio phases (top 6 bits -> 64-entry cosine LUT, amplitude = +/-96)
    wire [31:0] phi0 = audio_nco;
    wire [31:0] phi1 = audio_nco + fm_step;
    wire [31:0] phi2 = audio_nco + fm_step_2;
    wire [31:0] phi3 = audio_nco + fm_step_3;

    // Quarter-wave cosine function (6-bit phase -> signed [-96 .. +96])
    function signed [11:0] cos64_a96;
        input [5:0] idx;
        reg        neg;
        reg [3:0]  qa;
        reg [6:0]  mag;
        begin
            // cos(x): [0..15] +cos, [16..31] -cos(rev), [32..47] -cos, [48..63] +cos(rev)
            neg = idx[5] ^ idx[4];
            qa  = idx[4] ? (~idx[3:0]) : idx[3:0];
            case (qa)
                4'd0:  mag = 7'd96;
                4'd1:  mag = 7'd95;
                4'd2:  mag = 7'd93;
                4'd3:  mag = 7'd90;
                4'd4:  mag = 7'd86;
                4'd5:  mag = 7'd81;
                4'd6:  mag = 7'd75;
                4'd7:  mag = 7'd68;
                4'd8:  mag = 7'd60;
                4'd9:  mag = 7'd52;
                4'd10: mag = 7'd43;
                4'd11: mag = 7'd34;
                4'd12: mag = 7'd24;
                4'd13: mag = 7'd14;
                4'd14: mag = 7'd5;
                default: mag = 7'd0;
            endcase
            cos64_a96 = neg ? -$signed({5'b00000, mag}) : $signed({5'b00000, mag});
        end
    endfunction

    wire signed [11:0] a0 = cos64_a96(phi0[31:26]);
    wire signed [11:0] a1 = cos64_a96(phi1[31:26]);
    wire signed [11:0] a2 = cos64_a96(phi2[31:26]);
    wire signed [11:0] a3 = cos64_a96(phi3[31:26]);

    // Pure RF-PWM (Mode 0 fallback, video-only deterministic 5 levels)
    reg [3:0] pwm_first_half;
    always @(*) begin
        if (is_sync || eff_env >= 8'd245)      pwm_first_half = 4'b1111; // 50.0% -> 100.0%
        else if (eff_env >= 8'd208)            pwm_first_half = 4'b0111; // 37.5% ->  92.4%
        else if (eff_env >= 8'd139)            pwm_first_half = 4'b0110; // 25.0% ->  70.7%
        else if (eff_env >= 8'd49)             pwm_first_half = 4'b0010; // 12.5% ->  38.3%
        else                                   pwm_first_half = 4'b0000; //  0.0% ->   0.0%
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            half_phase  <= 1'b0;
            audio_nco   <= 32'd0;
            p1_rf_en    <= 1'b0;
            p1_ds_mode  <= 1'b1;
            p1_pwm_bits <= 4'b0000;
            p1_x0       <= 12'sd0;
            p1_x1       <= 12'sd0;
            p1_x2       <= 12'sd0;
            p1_x3       <= 12'sd0;
        end else begin
            half_phase  <= ~half_phase;
            audio_nco   <= audio_nco + fm_step_4;
            p1_rf_en    <= rf_en;
            p1_ds_mode  <= ds_mode;
            p1_pwm_bits <= half_phase ? 4'b0000 : pwm_first_half;
            p1_x0       <= v0 + a0;
            p1_x1       <= v1 + a1;
            p1_x2       <= v2 + a2;
            p1_x3       <= v3 + a3;
        end
    end

    // -------------------------------------------------------------------------
    // Pipeline Stage 2: 4-Lane Parallel Bandpass Delta-Sigma (NTF = 1 + z^-4)
    //   Exact spectral null at fs/8 = 49.750 MHz, wide quiet notch through 56.25 MHz.
    //   Q = +/-512 (exact bit-width clean power of 2).
    // -------------------------------------------------------------------------
    localparam signed [11:0] Q_POS =  12'sd512;
    localparam signed [11:0] Q_NEG = -12'sd512;

    reg signed [11:0] err0, err1, err2, err3;

    wire signed [11:0] u0 = p1_x0 + err0;
    wire signed [11:0] u1 = p1_x1 + err1;
    wire signed [11:0] u2 = p1_x2 + err2;
    wire signed [11:0] u3 = p1_x3 + err3;

    wire b0 = ~u0[11]; // 1 if u0 >= 0, else 0
    wire b1 = ~u1[11];
    wire b2 = ~u2[11];
    wire b3 = ~u3[11];

    always @(posedge clk) begin
        if (!rst_n) begin
            err0    <= 12'sd0;
            err1    <= 12'sd0;
            err2    <= 12'sd0;
            err3    <= 12'sd0;
            rf_bits <= 4'b0000;
        end else if (!p1_rf_en) begin
            err0    <= 12'sd0;
            err1    <= 12'sd0;
            err2    <= 12'sd0;
            err3    <= 12'sd0;
            rf_bits <= 4'b0000;
        end else if (!p1_ds_mode) begin
            err0    <= 12'sd0;
            err1    <= 12'sd0;
            err2    <= 12'sd0;
            err3    <= 12'sd0;
            rf_bits <= p1_pwm_bits;
        end else begin
            rf_bits <= {b3, b2, b1, b0};
            err0    <= (b0 ? Q_POS : Q_NEG) - u0;
            err1    <= (b1 ? Q_POS : Q_NEG) - u1;
            err2    <= (b2 ? Q_POS : Q_NEG) - u2;
            err3    <= (b3 ? Q_POS : Q_NEG) - u3;
        end
    end

endmodule
