// =============================================================================
// Module: rf_uhf_mod_1bit
// Project: pin2tv (UHF DS-13 471.250 MHz PAL-D/K + 477.750 MHz FM Sound Modulator)
// Standard: Strict Verilog-2001 (Spartan-6 ISE 14.7)
// Architecture (377.000 Mbps = 4 samples/cycle @ 94.250 MHz, 3rd Nyquist Zone):
//   - Vision IF = fs/4 = 94.250 MHz  -> 3rd Nyquist image = 377 +  94.25 = 471.250 MHz
//   - Audio  IF = 100.750 MHz        -> 3rd Nyquist image = 377 + 100.75 = 477.750 MHz (+6.500 MHz PAL-D/K)
//   - ds_mode = 1 ("dS- On", Default):
//       2-way interleaved Bandpass Delta-Sigma: NTF(z) = 1 + z^-2
//         Exact spectral null at fs/4 (94.25 MHz & 471.25 MHz), wide quiet notch
//         through +6.5 MHz audio carrier (477.75 MHz).
//       4-phase Vision carrier (+Av, +Av, -Av, -Av) boosts RF power by +3.01 dB
//       with zero multipliers! (Av_sync = 366, Aa = 128 -> peak 494 < Q = 512,
//       unconditionally stable, A/V = -11.9 dB, Vision SNR ~47-50 dB!)
//   - ds_mode = 0 ("CAr-On", Maximum-Power OOK Channel Verification Mode):
//       Direct bit-order-immune 94.25 MHz square-wave OOK (5th harmonic = 471.250 MHz):
//         Sync tip    : 4'b1100 (50% duty -> 100.0% max power, +2.85 dB above DS-Sync)
//         Blank/Black : 4'b0100 (25% duty ->  70.7% power)
//         White       : 4'b0000 ( 0% duty ->   0.0% power)
//   - rf_en = 0: Strictly silent 4'b0000.
//   - Output bit mapping: rf_bits[0]=t0 -> OSERDES2.D1 (shifted out first per UG381/OSERDES2.v)
//                         rf_bits[3]=t3 -> OSERDES2.D4 (shifted out last)
// =============================================================================

`timescale 1ns / 1ps

module rf_uhf_mod_1bit (
    input  wire               clk,          // 94.250 MHz (4 RF bits/cycle = 377.000 Mbps)
    input  wire               rst_n,
    input  wire               rf_en,        // 1 = transmit enabled, 0 = silent (4'b0000)
    input  wire               ds_mode,      // 1 = dS- On (BP-DSM Video+Audio), 0 = CAr-On (Max OOK)
    input  wire               is_sync,      // 1 = sync tip (100% vision amplitude)
    input  wire [7:0]         env_amp,      // Vision AM envelope (0..255; Sync=255, Blank=191, Black=179, White=32)
    input  wire signed [23:0] fm_dev_step,  // Signed FM phase-step offset for 100.750 MHz sound NCO
    output reg  [3:0]         rf_bits       // 4-bit word to OSERDES2 (bit 0 = D1 earliest, bit 3 = D4 latest)
);

    // -------------------------------------------------------------------------
    // 100.750 MHz Audio IF NCO @ 377.000 MSps (3rd Nyquist -> 477.750000 MHz)
    //   Nominal step = (100.75 / 377.0) * 2^32 = 1,147,754,016.21 -> 32'd1147754016
    //   Exact RF frequency = 377,000,000 + 100,749,999.98 = 477,749,999.98 Hz
    // -------------------------------------------------------------------------
    localparam [31:0] AUDIO_STEP_NOM = 32'd1147754016;

    wire [31:0] fm_step   = AUDIO_STEP_NOM + {{8{fm_dev_step[23]}}, fm_dev_step};
    wire [31:0] fm_step_2 = {fm_step[30:0], 1'b0};
    wire [31:0] fm_step_3 = fm_step_2 + fm_step;
    wire [31:0] fm_step_4 = {fm_step[29:0], 2'b00};

    reg [31:0] audio_nco;

    // -------------------------------------------------------------------------
    // Pipeline Stage 1: Compute 4 parallel Vision (+Av,+Av,-Av,-Av) + Audio samples
    // -------------------------------------------------------------------------
    reg               p1_rf_en;
    reg               p1_ds_mode;
    reg [3:0]         p1_car_bits;
    reg signed [11:0] p1_x0, p1_x1, p1_x2, p1_x3;

    // Vision amplitude Av = 1.4375 * eff_env (Sync=255 -> 366 = 0.715*Q, White=32 -> 46)
    wire [7:0]  eff_env = is_sync ? 8'd255 : env_amp;
    wire [9:0]  av_mag  = {2'b00, eff_env} + {4'b0000, eff_env[7:2]} +
                          {5'b00000, eff_env[7:3]} + {6'b000000, eff_env[7:4]};

    wire signed [11:0] av_pos = $signed({2'b00, av_mag});
    wire signed [11:0] av_neg = -$signed({2'b00, av_mag});

    // 4 parallel audio phases (top 6 bits -> 64-entry quarter-wave cosine LUT, peak = +/-128)
    wire [31:0] phi0 = audio_nco;
    wire [31:0] phi1 = audio_nco + fm_step;
    wire [31:0] phi2 = audio_nco + fm_step_2;
    wire [31:0] phi3 = audio_nco + fm_step_3;

    function signed [11:0] cos64_a128;
        input [5:0] idx;
        reg        neg;
        reg [3:0]  qa;
        reg [7:0]  mag;
        begin
            neg = idx[5] ^ idx[4];
            qa  = idx[4] ? (~idx[3:0]) : idx[3:0];
            case (qa)
                4'd0:  mag = 8'd128;
                4'd1:  mag = 8'd127;
                4'd2:  mag = 8'd124;
                4'd3:  mag = 8'd120;
                4'd4:  mag = 8'd115;
                4'd5:  mag = 8'd108;
                4'd6:  mag = 8'd100;
                4'd7:  mag = 8'd91;
                4'd8:  mag = 8'd80;
                4'd9:  mag = 8'd69;
                4'd10: mag = 8'd57;
                4'd11: mag = 8'd45;
                4'd12: mag = 8'd32;
                4'd13: mag = 8'd19;
                4'd14: mag = 8'd6;
                default: mag = 8'd0;
            endcase
            cos64_a128 = neg ? -$signed({4'b0000, mag}) : $signed({4'b0000, mag});
        end
    endfunction

    wire signed [11:0] a0 = cos64_a128(phi0[31:26]);
    wire signed [11:0] a1 = cos64_a128(phi1[31:26]);
    wire signed [11:0] a2 = cos64_a128(phi2[31:26]);
    wire signed [11:0] a3 = cos64_a128(phi3[31:26]);

    // CAr-On strong OOK pattern (5th harmonic = 471.250 MHz, immune to bit order)
    reg [3:0] car_ook_bits;
    always @(*) begin
        if (is_sync)                 car_ook_bits = 4'b1100; // 100.0% max physical power
        else if (eff_env >= 8'd110)  car_ook_bits = 4'b0100; //  70.7% blank / dark gray / black
        else                         car_ook_bits = 4'b0000; //   0.0% bright / white
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            audio_nco   <= 32'd0;
            p1_rf_en    <= 1'b0;
            p1_ds_mode  <= 1'b1;
            p1_car_bits <= 4'b0000;
            p1_x0       <= 12'sd0;
            p1_x1       <= 12'sd0;
            p1_x2       <= 12'sd0;
            p1_x3       <= 12'sd0;
        end else begin
            audio_nco   <= audio_nco + fm_step_4;
            p1_rf_en    <= rf_en;
            p1_ds_mode  <= ds_mode;
            p1_car_bits <= car_ook_bits;
            // 4-phase vision carrier (+Av, +Av, -Av, -Av) + FM audio
            p1_x0       <= av_pos + a0;
            p1_x1       <= av_pos + a1;
            p1_x2       <= av_neg + a2;
            p1_x3       <= av_neg + a3;
        end
    end

    // -------------------------------------------------------------------------
    // Pipeline Stage 2: 2-Way Interleaved Bandpass Delta-Sigma (NTF = 1 + z^-2)
    //   Even lane processes t0 -> t2; Odd lane processes t1 -> t3 in parallel.
    //   Q = +/-512 (unconditionally stable for |x| <= 512; peak |x| = 494).
    // -------------------------------------------------------------------------
    localparam signed [11:0] Q_POS =  12'sd512;
    localparam signed [11:0] Q_NEG = -12'sd512;

    reg signed [11:0] err_even;
    reg signed [11:0] err_odd;

    // Even lane: sample 0 -> sample 2
    wire signed [11:0] u0     = p1_x0 + err_even;
    wire               b0     = ~u0[11];
    wire signed [11:0] e_ev_m = (b0 ? Q_POS : Q_NEG) - u0;
    wire signed [11:0] u2     = p1_x2 + e_ev_m;
    wire               b2     = ~u2[11];
    wire signed [11:0] e_ev_n = (b2 ? Q_POS : Q_NEG) - u2;

    // Odd lane: sample 1 -> sample 3
    wire signed [11:0] u1     = p1_x1 + err_odd;
    wire               b1     = ~u1[11];
    wire signed [11:0] e_od_m = (b1 ? Q_POS : Q_NEG) - u1;
    wire signed [11:0] u3     = p1_x3 + e_od_m;
    wire               b3     = ~u3[11];
    wire signed [11:0] e_od_n = (b3 ? Q_POS : Q_NEG) - u3;

    always @(posedge clk) begin
        if (!rst_n) begin
            err_even <= 12'sd0;
            err_odd  <= 12'sd0;
            rf_bits  <= 4'b0000;
        end else if (!p1_rf_en) begin
            err_even <= 12'sd0;
            err_odd  <= 12'sd0;
            rf_bits  <= 4'b0000;
        end else if (!p1_ds_mode) begin
            err_even <= 12'sd0;
            err_odd  <= 12'sd0;
            rf_bits  <= p1_car_bits;
        end else begin
            rf_bits  <= {b3, b2, b1, b0}; // bit 0 = t0 (D1), bit 3 = t3 (D4)
            err_even <= e_ev_n;
            err_odd  <= e_od_n;
        end
    end

endmodule
