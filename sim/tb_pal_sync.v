// =============================================================================
// Testbench: tb_pal_sync
// Project: pin2tv (Milestone 1 — Strict 625-Line PAL-D Timing Self-Check)
// Standard: Strict Verilog-2001
// Verifies a complete 625-line (1,250 half-line = 3,980,000 clock) PAL frame:
//   - Half-line period = 3,184 clocks exact
//   - 5 broad V-sync pulses (2,716 clks) + 5 post-eq (234 clks) + 5 pre-eq (234 clks)
//     in BOTH Field 1 and Field 2 with exact 625 half-line interlace offset
//   - Normal line H-sync (468 clks), back porch (577), active (5,174), front porch (149)
//   - Active interlaced line counts (Field 1: 288 even lines; Field 2: 287 odd lines)
// =============================================================================

`timescale 1ns / 1ps

module tb_pal_sync;

    reg         clk;
    reg         rst_n;
    wire        sync_active;
    wire        blank_active;
    wire        video_active;
    wire        field_odd;
    wire        vsync_pulse;
    wire [12:0] active_x;
    wire [9:0]  frame_y;
    wire [10:0] hl_idx;
    wire [11:0] h_half_cnt;

    pal_sync_gen dut (
        .clk          (clk),
        .rst_n        (rst_n),
        .sync_active  (sync_active),
        .blank_active (blank_active),
        .video_active (video_active),
        .field_odd    (field_odd),
        .vsync_pulse  (vsync_pulse),
        .active_x     (active_x),
        .frame_y      (frame_y),
        .hl_idx       (hl_idx),
        .h_half_cnt   (h_half_cnt)
    );

    // 99.5 MHz clock (~5.025 ns half-period; cycle-accurate simulation)
    initial clk = 1'b0;
    always #5 clk = ~clk;

    integer errors;
    integer hl;
    integer c;
    integer sync_cnt_in_hl;
    integer vid_cnt_in_hl;
    integer broad_f1, broad_f2;
    integer pre_eq_f1, pre_eq_f2;
    integer post_eq_f1, post_eq_f2;
    integer normal_hsync_cnt;
    integer vsync_pulses;
    integer active_lines_f1, active_lines_f2;
    integer vid_cnt_full_line;

    initial begin
        errors           = 0;
        broad_f1         = 0;
        broad_f2         = 0;
        pre_eq_f1        = 0;
        pre_eq_f2        = 0;
        post_eq_f1       = 0;
        post_eq_f2       = 0;
        normal_hsync_cnt = 0;
        vsync_pulses     = 0;
        active_lines_f1  = 0;
        active_lines_f2  = 0;
        vid_cnt_full_line = 0;

        rst_n = 1'b0;
        repeat (4) @(posedge clk);
        @(negedge clk);
        rst_n = 1'b1;

        // Advance 1 edge so registered outputs reflect hl=0, h_cnt=0
        @(posedge clk);
        #1;

        for (hl = 0; hl < 1250; hl = hl + 1) begin
            sync_cnt_in_hl = 0;
            vid_cnt_in_hl  = 0;

            for (c = 0; c < 3184; c = c + 1) begin
                if (hl_idx !== hl[10:0] || h_half_cnt !== c[11:0]) begin
                    if (errors < 10) begin
                        $display("FAIL: Counter mismatch at expected hl=%0d c=%0d, got hl=%0d c=%0d",
                                 hl, c, hl_idx, h_half_cnt);
                    end
                    errors = errors + 1;
                end

                if (sync_active && video_active) begin
                    if (errors < 10) begin
                        $display("FAIL: sync_active & video_active overlap at hl=%0d c=%0d", hl, c);
                    end
                    errors = errors + 1;
                end

                if (sync_active)  sync_cnt_in_hl = sync_cnt_in_hl + 1;
                if (video_active) vid_cnt_in_hl  = vid_cnt_in_hl + 1;

                if (vsync_pulse) begin
                    vsync_pulses = vsync_pulses + 1;
                    if (!((hl == 0 && c == 0) || (hl == 625 && c == 0))) begin
                        $display("FAIL: Unexpected vsync_pulse at hl=%0d c=%0d", hl, c);
                        errors = errors + 1;
                    end
                end

                // Check exact horizontal active boundaries on a representative active line (hl=100,101)
                if (hl == 100) begin
                    if (c < 468 && !sync_active) errors = errors + 1;
                    if (c >= 468 && c < 1045 && (sync_active || video_active)) errors = errors + 1;
                    if (c >= 1045 && !video_active) errors = errors + 1;
                    if (c == 1045 && active_x !== 13'd0) begin
                        $display("FAIL: active_x start != 0 (got %0d)", active_x);
                        errors = errors + 1;
                    end
                end
                if (hl == 101) begin
                    // 6218 - 3184 = 3034 is last active clock; 3035..3183 is 149-clock front porch
                    if (c <= 3034 && !video_active) errors = errors + 1;
                    if (c == 3034 && active_x !== 13'd5173) begin
                        $display("FAIL: active_x end != 5173 (got %0d)", active_x);
                        errors = errors + 1;
                    end
                    if (c > 3034 && (sync_active || video_active)) errors = errors + 1;
                end

                @(posedge clk);
                #1;
            end

            // Classify half-line sync pulse width
            if (hl <= 4) begin
                if (sync_cnt_in_hl == 2716) broad_f1 = broad_f1 + 1;
                else begin $display("FAIL: F1 broad hl=%0d sync_cnt=%0d", hl, sync_cnt_in_hl); errors = errors + 1; end
            end else if (hl >= 5 && hl <= 9) begin
                if (sync_cnt_in_hl == 234) post_eq_f1 = post_eq_f1 + 1;
                else begin $display("FAIL: F1 post-eq hl=%0d sync_cnt=%0d", hl, sync_cnt_in_hl); errors = errors + 1; end
            end else if (hl >= 620 && hl <= 624) begin
                if (sync_cnt_in_hl == 234) pre_eq_f2 = pre_eq_f2 + 1;
                else begin $display("FAIL: F2 pre-eq hl=%0d sync_cnt=%0d", hl, sync_cnt_in_hl); errors = errors + 1; end
            end else if (hl >= 625 && hl <= 629) begin
                if (sync_cnt_in_hl == 2716) broad_f2 = broad_f2 + 1;
                else begin $display("FAIL: F2 broad hl=%0d sync_cnt=%0d", hl, sync_cnt_in_hl); errors = errors + 1; end
            end else if (hl >= 630 && hl <= 634) begin
                if (sync_cnt_in_hl == 234) post_eq_f2 = post_eq_f2 + 1;
                else begin $display("FAIL: F2 post-eq hl=%0d sync_cnt=%0d", hl, sync_cnt_in_hl); errors = errors + 1; end
            end else if (hl >= 1245) begin
                if (sync_cnt_in_hl == 234) pre_eq_f1 = pre_eq_f1 + 1;
                else begin $display("FAIL: F1 pre-eq hl=%0d sync_cnt=%0d", hl, sync_cnt_in_hl); errors = errors + 1; end
            end else begin
                if ((hl % 2) == 0) begin
                    if (sync_cnt_in_hl == 468) normal_hsync_cnt = normal_hsync_cnt + 1;
                    else begin $display("FAIL: Normal even hl=%0d sync_cnt=%0d", hl, sync_cnt_in_hl); errors = errors + 1; end
                end else begin
                    if (sync_cnt_in_hl != 0) begin
                        $display("FAIL: Normal odd hl=%0d unexpected sync_cnt=%0d", hl, sync_cnt_in_hl);
                        errors = errors + 1;
                    end
                end
            end

            // Track active video clocks per full line (even + odd half-line pair)
            if ((hl % 2) == 0) begin
                vid_cnt_full_line = vid_cnt_in_hl;
            end else begin
                vid_cnt_full_line = vid_cnt_full_line + vid_cnt_in_hl;
                if (vid_cnt_full_line > 0) begin
                    if (vid_cnt_full_line != 5174) begin
                        $display("FAIL: Active line ending hl=%0d had %0d active clks (expected 5174)",
                                 hl, vid_cnt_full_line);
                        errors = errors + 1;
                    end
                    if (hl < 625) active_lines_f1 = active_lines_f1 + 1;
                    else          active_lines_f2 = active_lines_f2 + 1;
                end
            end
        end

        // Verify frame wrap-around back to hl=0, h_half_cnt=0
        if (hl_idx !== 11'd0 || h_half_cnt !== 12'd0) begin
            $display("FAIL: Frame did not wrap to hl=0, c=0 (got hl=%0d c=%0d)", hl_idx, h_half_cnt);
            errors = errors + 1;
        end

        if (broad_f1 !== 5 || broad_f2 !== 5)       begin $display("FAIL: Broad pulses F1=%0d F2=%0d", broad_f1, broad_f2); errors = errors + 1; end
        if (post_eq_f1 !== 5 || post_eq_f2 !== 5)   begin $display("FAIL: Post-eq pulses F1=%0d F2=%0d", post_eq_f1, post_eq_f2); errors = errors + 1; end
        if (pre_eq_f1 !== 5 || pre_eq_f2 !== 5)     begin $display("FAIL: Pre-eq pulses F1=%0d F2=%0d", pre_eq_f1, pre_eq_f2); errors = errors + 1; end
        if (vsync_pulses !== 2)                     begin $display("FAIL: vsync_pulses=%0d (expected 2)", vsync_pulses); errors = errors + 1; end
        if (active_lines_f1 !== 288 || active_lines_f2 !== 287) begin
            $display("FAIL: Active lines F1=%0d F2=%0d (expected 288 & 287)", active_lines_f1, active_lines_f2);
            errors = errors + 1;
        end

        if (errors == 0) begin
            $display("PASS: tb_pal_sync verified full 625-line frame (1250x3184 clks, 5+5+5 VBI pulses x2 fields, 288+287 active lines, 5174 clks/line).");
        end else begin
            $display("FAIL: tb_pal_sync detected %0d error(s).", errors);
        end

        $finish;
    end

endmodule
