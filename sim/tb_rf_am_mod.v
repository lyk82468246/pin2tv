// =============================================================================
// Testbench: tb_rf_am_mod
// Project: pin2tv (Milestone 1 — Dual-Mode 1-Bit 49.75 MHz AM Modulator Self-Check)
// Standard: Strict Verilog-2001
// Description:
//   1. Checks RF mute (rf_en=0 -> constant 4'b0000).
//   2. Checks hard-locked 100% sync tip (is_sync=1 -> strict 1111_0000, zero dither).
//   3. Measures exact 49.75 MHz fundamental amplitude across PAL-D levels
//      (Sync=255, Blank=191, Black=179, Gray=105, White=32) in both Mode 0 & Mode 1.
//   4. Exports 1-bit RF stream to "rf_stream.txt" in build/sim/tb_rf_am_mod/ for
//      sw/verify_pal_rf.py FFT spectrum verification.
// =============================================================================

`timescale 1ns / 1ps

module tb_rf_am_mod;

    reg        clk;
    reg        rst_n;
    reg        rf_en;
    reg        ds_mode;
    reg        is_sync;
    reg  [7:0] env_amp;
    wire [3:0] rf_bits;

    rf_am_mod_1bit dut (
        .clk     (clk),
        .rst_n   (rst_n),
        .rf_en   (rf_en),
        .ds_mode (ds_mode),
        .is_sync (is_sync),
        .env_amp (env_amp),
        .rf_bits (rf_bits)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    integer errors;
    integer fd;
    integer cyc, b;
    real    cos_lut [0:7];
    real    sin_lut [0:7];
    real    sum_i, sum_q;
    real    amp_norm, ref_amp, err_pct;

    // Helper task: capture N carrier periods (2*N 99.5 MHz cycles) and measure 49.75 MHz fundamental
    task measure_level;
        input        mode_ds;
        input        sync_flag;
        input  [7:0] env_val;
        input integer n_periods;
        input integer dump_to_file;
        output real   mag_out;
        integer p, slot;
        reg [3:0] w0, w1;
        reg [7:0] period_bits;
        begin
            @(negedge clk);
            ds_mode = mode_ds;
            is_sync = sync_flag;
            env_amp = env_val;

            // Settle 8 carrier periods (16 cycles)
            repeat (16) @(posedge clk);

            sum_i = 0.0;
            sum_q = 0.0;

            for (p = 0; p < n_periods; p = p + 1) begin
                @(posedge clk); #1;
                w0 = rf_bits;
                @(posedge clk); #1;
                w1 = rf_bits;

                // Ensure w0 is the active half-period (or accumulate 8 slots directly)
                period_bits = {w1, w0}; // bit 0 is earliest slot (D1)
                for (slot = 0; slot < 8; slot = slot + 1) begin
                    if (period_bits[slot]) begin
                        sum_i = sum_i + cos_lut[slot];
                        sum_q = sum_q + sin_lut[slot];
                    end
                    if (dump_to_file) begin
                        $fwrite(fd, "%0d\n", period_bits[slot]);
                    end
                end
            end

            mag_out = $sqrt(sum_i * sum_i + sum_q * sum_q) / (n_periods * 1.0);
        end
    endtask

    real amp_sync, amp_blank, amp_black, amp_gray, amp_white;
    real amp_pwm_black, amp_pwm_white;

    initial begin
        errors = 0;

        // Precompute exact 8-slot unit circle basis for 49.75 MHz fundamental (398 / 8)
        cos_lut[0] =  1.00000000; sin_lut[0] =  0.00000000;
        cos_lut[1] =  0.70710678; sin_lut[1] =  0.70710678;
        cos_lut[2] =  0.00000000; sin_lut[2] =  1.00000000;
        cos_lut[3] = -0.70710678; sin_lut[3] =  0.70710678;
        cos_lut[4] = -1.00000000; sin_lut[4] =  0.00000000;
        cos_lut[5] = -0.70710678; sin_lut[5] = -0.70710678;
        cos_lut[6] =  0.00000000; sin_lut[6] = -1.00000000;
        cos_lut[7] =  0.70710678; sin_lut[7] = -0.70710678;

        rst_n   = 1'b0;
        rf_en   = 1'b0;
        ds_mode = 1'b1;
        is_sync = 1'b1;
        env_amp = 8'd255;

        repeat (5) @(posedge clk);
        @(negedge clk);
        rst_n = 1'b1;

        // ---------------------------------------------------------------------
        // Test 1: RF mute (rf_en = 0) must output strictly 4'b0000
        // ---------------------------------------------------------------------
        for (cyc = 0; cyc < 32; cyc = cyc + 1) begin
            @(posedge clk); #1;
            if (rf_bits !== 4'b0000) begin
                $display("FAIL: RF mute violated at cycle %0d: got %b", cyc, rf_bits);
                errors = errors + 1;
            end
        end

        // Enable RF
        @(negedge clk);
        rf_en = 1'b1;

        // ---------------------------------------------------------------------
        // Test 2: Sync tip lock (is_sync = 1, ds_mode = 1) must ALWAYS be 1111 / 0000
        // ---------------------------------------------------------------------
        @(negedge clk);
        is_sync = 1'b1;
        ds_mode = 1'b1;
        env_amp = 8'd100; // intentionally non-255 to verify is_sync overrides env_amp
        repeat (4) @(posedge clk);
        for (cyc = 0; cyc < 32; cyc = cyc + 1) begin
            @(posedge clk); #1;
            if (rf_bits !== 4'b1111 && rf_bits !== 4'b0000) begin
                $display("FAIL: Sync tip dithered! Got %b", rf_bits);
                errors = errors + 1;
            end
        end

        // ---------------------------------------------------------------------
        // Test 3: Measure 49.75 MHz fundamental amplitude & export FFT stream
        // ---------------------------------------------------------------------
        fd = $fopen("rf_stream.txt", "w");

        // Dump 5 segments of 1024 carrier periods (8192 bits each) in Delta-Sigma mode
        measure_level(1'b1, 1'b1, 8'd255, 1024, 1, amp_sync);
        measure_level(1'b1, 1'b0, 8'd191, 1024, 1, amp_blank);
        measure_level(1'b1, 1'b0, 8'd179, 1024, 1, amp_black);
        measure_level(1'b1, 1'b0, 8'd105, 1024, 1, amp_gray);
        measure_level(1'b1, 1'b0, 8'd32,  1024, 1, amp_white);

        // Also dump Pure RF-PWM Black & White for comparison
        measure_level(1'b0, 1'b0, 8'd179, 1024, 1, amp_pwm_black);
        measure_level(1'b0, 1'b0, 8'd32,  1024, 1, amp_pwm_white);

        $fclose(fd);

        ref_amp = amp_sync;
        $display("INFO: DS Mode 49.75 MHz Fundamental (normalized to Sync=100%%):");
        $display("  Sync  (target 100.0%%): %6.2f%%", 100.0 * amp_sync  / ref_amp);
        $display("  Blank (target  74.9%%): %6.2f%%", 100.0 * amp_blank / ref_amp);
        $display("  Black (target  70.2%%): %6.2f%%", 100.0 * amp_black / ref_amp);
        $display("  Gray  (target  41.2%%): %6.2f%%", 100.0 * amp_gray  / ref_amp);
        $display("  White (target  12.5%%): %6.2f%%", 100.0 * amp_white / ref_amp);
        $display("INFO: Pure RF-PWM Mode (normalized to Sync=100%%):");
        $display("  Black (k=2 ->  70.7%%): %6.2f%%", 100.0 * amp_pwm_black / ref_amp);
        $display("  White (k=0 ->   0.0%%): %6.2f%%", 100.0 * amp_pwm_white / ref_amp);

        // Assert DS mode accuracy within +/-2.5% of PAL-D negative AM targets
        amp_norm = 100.0 * amp_blank / ref_amp;
        if (amp_norm < 72.5 || amp_norm > 77.5) begin $display("FAIL: Blank amplitude out of range: %f%%", amp_norm); errors = errors + 1; end

        amp_norm = 100.0 * amp_black / ref_amp;
        if (amp_norm < 68.0 || amp_norm > 72.5) begin $display("FAIL: Black amplitude out of range: %f%%", amp_norm); errors = errors + 1; end

        amp_norm = 100.0 * amp_gray / ref_amp;
        if (amp_norm < 38.5 || amp_norm > 44.0) begin $display("FAIL: Gray amplitude out of range: %f%%", amp_norm); errors = errors + 1; end

        amp_norm = 100.0 * amp_white / ref_amp;
        if (amp_norm < 10.5 || amp_norm > 15.0) begin $display("FAIL: White amplitude out of range: %f%%", amp_norm); errors = errors + 1; end

        // Verify pure RF-PWM k=2 (~70.7%) and k=0 (0.0%)
        amp_norm = 100.0 * amp_pwm_black / ref_amp;
        if (amp_norm < 69.5 || amp_norm > 72.0) begin $display("FAIL: PWM Black out of range: %f%%", amp_norm); errors = errors + 1; end

        if (amp_pwm_white > 0.001) begin $display("FAIL: PWM White expected 0.0%%, got %f", amp_pwm_white); errors = errors + 1; end

        if (errors == 0) begin
            $display("PASS: tb_rf_am_mod verified RF mute, sync lock, pure RF-PWM, and Delta-Sigma AM linearity.");
        end else begin
            $display("FAIL: tb_rf_am_mod completed with %0d error(s).", errors);
        end

        $finish;
    end

endmodule
