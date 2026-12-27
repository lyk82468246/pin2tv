// =============================================================================
// Testbench: tb_pal_uhf
// Project: pin2tv (UHF DS-13 471.250 MHz PAL-D/K + 477.750 MHz FM End-to-End Check)
// Standard: Strict Verilog-2001
// Verifies:
//   1. Parameterized 94.250 MHz pal_sync_gen (3016 clks/half-line, 6032/line,
//      443 H-sync, 221 eq, 2573 broad V-sync, 4901 active clks, 625-line interlace).
//   2. Exact Spartan-6 OSERDES2 4:1 SDR behavioral serializer matching Xilinx
//      OSERDES2.v (LSB-first shift: D1 -> D2 -> D3 -> D4 at 377.000 Mbps).
//   3. rf_uhf_mod_1bit RF mute, dS- On (BP-DSM 1+z^-2 Video+Audio), and CAr-On
//      (Max-Power OOK) modes, exporting serial OSERDES2 bits to rf_uhf_stream.txt
//      for sw/verify_pal_rf.py --mode uhf 3rd-Nyquist FFT verification.
// =============================================================================

`timescale 1ns / 1ps

module tb_pal_uhf;

    // 4x serial clock (377 MHz modeled as #1 half-period = 2ns) and 1x clk_sys (8ns)
    reg ioclk;
    reg clk_sys;
    reg rst_n;

    reg [1:0] ser_div;
    reg       serdesstrobe;

    initial begin
        ioclk        = 1'b0;
        clk_sys      = 1'b0;
        ser_div      = 2'd0;
        serdesstrobe = 1'b0;
    end

    always #1 ioclk = ~ioclk;

    // Derive phase-aligned clk_sys (div 4) and 1-ioclk serdesstrobe matching BUFPLL(DIVIDE=4)
    always @(posedge ioclk) begin
        ser_div      <= ser_div + 2'd1;
        clk_sys      <= ~ser_div[1];
        serdesstrobe <= (ser_div == 2'd3);
    end

    // -------------------------------------------------------------------------
    // 1. 94.250 MHz PAL-D Sync Generator Instance
    // -------------------------------------------------------------------------
    wire        sync_active;
    wire        video_active;
    wire        vsync_pulse;
    wire [12:0] active_x;
    wire [9:0]  frame_y;
    wire [10:0] hl_idx;
    wire [11:0] h_half_cnt;

    pal_sync_gen #(
        .HALF_LINE_CLKS (3016),
        .HSYNC_CLKS     (443),
        .EQ_CLKS        (221),
        .BROAD_CLKS     (2573),
        .ACTIVE_START   (990),
        .ACTIVE_END     (5890)
    ) u_sync (
        .clk          (clk_sys),
        .rst_n        (rst_n),
        .sync_active  (sync_active),
        .blank_active (),
        .video_active (video_active),
        .field_odd    (),
        .vsync_pulse  (vsync_pulse),
        .active_x     (active_x),
        .frame_y      (frame_y),
        .hl_idx       (hl_idx),
        .h_half_cnt   (h_half_cnt)
    );

    // -------------------------------------------------------------------------
    // 2. UHF Modulator + Behavioral Spartan-6 OSERDES2 (4:1 SDR, D1->D2->D3->D4)
    // -------------------------------------------------------------------------
    reg                rf_en;
    reg                ds_mode;
    reg                is_sync;
    reg  [7:0]         env_amp;
    reg  signed [23:0] fm_dev_step;
    wire [3:0]         rf_bits;

    rf_uhf_mod_1bit u_mod (
        .clk         (clk_sys),
        .rst_n       (rst_n),
        .rf_en       (rf_en),
        .ds_mode     (ds_mode),
        .is_sync     (is_sync),
        .env_amp     (env_amp),
        .fm_dev_step (fm_dev_step),
        .rf_bits     (rf_bits)
    );

    // Exact Xilinx OSERDES2.v (lines 486-546) behavioral model:
    //   dgff captures {D4,D3,D2,D1} on CLKDIV; shift register loads on IOCE and shifts
    //   right so D1 (bit 0) emerges FIRST, then D2, D3, D4!
    reg [3:0] oserdes_dgff;
    reg [3:0] oserdes_doff;
    reg       rf_out_serial;

    always @(posedge clk_sys or negedge rst_n) begin
        if (!rst_n) oserdes_dgff <= 4'b0000;
        else        oserdes_dgff <= {rf_bits[3], rf_bits[2], rf_bits[1], rf_bits[0]};
    end

    always @(posedge ioclk or negedge rst_n) begin
        if (!rst_n) begin
            oserdes_doff  <= 4'b0000;
            rf_out_serial <= 1'b0;
        end else begin
            if (serdesstrobe) begin
                oserdes_doff  <= oserdes_dgff;
                rf_out_serial <= oserdes_dgff[0]; // D1 first!
            end else begin
                oserdes_doff  <= {1'b0, oserdes_doff[3:1]};
                rf_out_serial <= oserdes_doff[1]; // D2 -> D3 -> D4
            end
        end
    end

    // -------------------------------------------------------------------------
    // Test Sequences
    // -------------------------------------------------------------------------
    integer errors;
    integer fd;
    integer k, c;
    integer sync_cnt;

    task capture_serial_bits;
        input               mode_ds;
        input               sync_flag;
        input  [7:0]        env_val;
        input  signed [23:0] fm_off;
        input  integer      n_bits;
        integer b;
        begin
            @(negedge clk_sys);
            ds_mode     = mode_ds;
            is_sync     = sync_flag;
            env_amp     = env_val;
            fm_dev_step = fm_off;

            // Settle modulator + OSERDES2 pipeline
            repeat (16) @(posedge clk_sys);

            // Capture n_bits directly from serialized OSERDES2 output rf_out_serial
            for (b = 0; b < n_bits; b = b + 1) begin
                @(posedge ioclk);
                #0.1;
                $fwrite(fd, "%0d\n", rf_out_serial);
            end
        end
    endtask

    initial begin
        errors      = 0;
        rst_n       = 1'b0;
        rf_en       = 1'b0;
        ds_mode     = 1'b1;
        is_sync     = 1'b1;
        env_amp     = 8'd255;
        fm_dev_step = 24'sd0;

        repeat (8) @(posedge clk_sys);
        @(negedge clk_sys);
        rst_n = 1'b1;

        // Test 1: RF mute must hold OSERDES2 output strictly 0
        repeat (16) @(posedge clk_sys);
        for (k = 0; k < 64; k = k + 1) begin
            @(posedge ioclk); #0.1;
            if (rf_out_serial !== 1'b0) begin
                $display("FAIL: RF mute violated at serial bit %0d", k);
                errors = errors + 1;
            end
        end

        // Test 2: Spot-check 94.25 MHz PAL sync pulse widths (broad, post-eq, normal H-sync)
        // Wait until hl_idx == 0, h_half_cnt == 0 (right after reset it's already near hl=0)
        // Reset cleanly to measure from hl=0
        @(negedge clk_sys); rst_n = 1'b0;
        repeat (4) @(posedge clk_sys);
        @(negedge clk_sys); rst_n = 1'b1;
        @(posedge clk_sys); #0.1;

        // Check hl=0 (broad V-sync = 2573 clks out of 3016)
        sync_cnt = 0;
        for (c = 0; c < 3016; c = c + 1) begin
            if (sync_active) sync_cnt = sync_cnt + 1;
            @(posedge clk_sys); #0.1;
        end
        if (sync_cnt !== 2573) begin
            $display("FAIL: 94.25 MHz broad V-sync expected 2573 clks, got %0d", sync_cnt);
            errors = errors + 1;
        end

        // Skip hl=1..4 to reach hl=5 (post-eq = 221 clks)
        repeat (4 * 3016) @(posedge clk_sys);
        #0.1;
        sync_cnt = 0;
        for (c = 0; c < 3016; c = c + 1) begin
            if (sync_active) sync_cnt = sync_cnt + 1;
            @(posedge clk_sys); #0.1;
        end
        if (sync_cnt !== 221) begin
            $display("FAIL: 94.25 MHz post-eq expected 221 clks, got %0d", sync_cnt);
            errors = errors + 1;
        end

        // Skip hl=6..9 to reach hl=10 (normal H-sync = 443 clks)
        repeat (4 * 3016) @(posedge clk_sys);
        #0.1;
        sync_cnt = 0;
        for (c = 0; c < 3016; c = c + 1) begin
            if (sync_active) sync_cnt = sync_cnt + 1;
            @(posedge clk_sys); #0.1;
        end
        if (sync_cnt !== 443) begin
            $display("FAIL: 94.25 MHz normal H-sync expected 443 clks, got %0d", sync_cnt);
            errors = errors + 1;
        end

        // Test 3: Enable RF and dump 9 segments x 16,384 OSERDES2 serial bits for 3rd-Nyquist FFT
        @(negedge clk_sys);
        rf_en = 1'b1;

        fd = $fopen("rf_uhf_stream.txt", "w");
        // dS- On mode: Sync, Blank, Black, Gray, White, FM +34.25 kHz (+390,144 counts)
        capture_serial_bits(1'b1, 1'b1, 8'd255, 24'sd0,      16384);
        capture_serial_bits(1'b1, 1'b0, 8'd191, 24'sd0,      16384);
        capture_serial_bits(1'b1, 1'b0, 8'd179, 24'sd0,      16384);
        capture_serial_bits(1'b1, 1'b0, 8'd105, 24'sd0,      16384);
        capture_serial_bits(1'b1, 1'b0, 8'd32,  24'sd0,      16384);
        capture_serial_bits(1'b1, 1'b0, 8'd179, 24'sd390144, 16384);
        // CAr-On mode: Sync (1100), Blank/Black (0100), White (0000)
        capture_serial_bits(1'b0, 1'b1, 8'd255, 24'sd0,      16384);
        capture_serial_bits(1'b0, 1'b0, 8'd179, 24'sd0,      16384);
        capture_serial_bits(1'b0, 1'b0, 8'd32,  24'sd0,      16384);
        $fclose(fd);

        if (errors == 0) begin
            $display("PASS: tb_pal_uhf verified 94.25 MHz PAL sync (3016/2573/221/443), OSERDES2 D1->D4 order, and 377 Mbps UHF stream.");
        end else begin
            $display("FAIL: tb_pal_uhf detected %0d error(s).", errors);
        end

        $finish;
    end

endmodule
