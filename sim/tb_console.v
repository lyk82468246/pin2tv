// =============================================================================
// Testbench: tb_console
// Project: pin2tv (Milestone 1 — Console Peripherals Self-Check)
// Standard: Strict Verilog-2001
// Verifies: key_debounce, seg7_panel, buzzer_beep
// =============================================================================

`timescale 1ns / 1ps

module tb_console;

    reg        clk;
    reg        rst_n;

    // key_debounce signals
    reg  [3:0] key_n;
    wire [3:0] key_state;
    wire [3:0] key_press;

    // seg7_panel signals
    wire [7:0] seg_n;
    wire [5:0] sel_n;

    // buzzer_beep signals
    reg        beep_trig;
    reg        beep_mute;
    wire       buzzer_n;

    key_debounce #(
        .NUM_KEYS        (4),
        .DEBOUNCE_CYCLES (8)
    ) u_keys (
        .clk       (clk),
        .rst_n     (rst_n),
        .key_n     (key_n),
        .key_state (key_state),
        .key_press (key_press)
    );

    // Display "C1.49.75"
    seg7_panel #(
        .DIGIT_CYCLES (4)
    ) u_seg7 (
        .clk     (clk),
        .rst_n   (rst_n),
        .char5   (6'd12), // C
        .char4   (6'd1),  // 1
        .char3   (6'd4),  // 4
        .char2   (6'd9),  // 9
        .char1   (6'd7),  // 7
        .char0   (6'd5),  // 5
        .dp_mask (6'b010100),
        .seg_n   (seg_n),
        .sel_n   (sel_n)
    );

    buzzer_beep #(
        .BEEP_CYCLES (6)
    ) u_buzzer (
        .clk      (clk),
        .rst_n    (rst_n),
        .trigger  (beep_trig),
        .mute     (beep_mute),
        .buzzer_n (buzzer_n)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    integer errors;
    integer press_count;
    integer k;
    reg [5:0] seen_digits;

    initial begin
        errors      = 0;
        press_count = 0;
        seen_digits = 6'b000000;

        rst_n     = 1'b0;
        key_n     = 4'b1111;
        beep_trig = 1'b0;
        beep_mute = 1'b0;

        repeat (4) @(posedge clk);
        @(negedge clk);
        rst_n = 1'b1;

        // 1. Short glitch (< DEBOUNCE_CYCLES=8) must be rejected
        @(negedge clk); key_n[0] = 1'b0;
        repeat (4) @(posedge clk);
        @(negedge clk); key_n[0] = 1'b1;
        for (k = 0; k < 10; k = k + 1) begin
            @(posedge clk); #1;
            if (key_press[0]) begin
                $display("FAIL: Glitch triggered key_press[0]");
                errors = errors + 1;
            end
        end

        // 2. Stable press (> DEBOUNCE_CYCLES) must fire exactly ONE key_press pulse
        @(negedge clk); key_n[0] = 1'b0;
        for (k = 0; k < 20; k = k + 1) begin
            @(posedge clk); #1;
            if (key_press[0]) press_count = press_count + 1;
        end
        if (press_count !== 1 || key_state[0] !== 1'b1) begin
            $display("FAIL: Stable key press expected 1 pulse & state=1, got pulses=%0d state=%b",
                     press_count, key_state[0]);
            errors = errors + 1;
        end
        @(negedge clk); key_n[0] = 1'b1;
        repeat (15) @(posedge clk);

        // 3. Verify 6-digit 7-seg scans all 6 digits & checks DP on digits 2 & 4
        for (k = 0; k < 30; k = k + 1) begin
            @(posedge clk); #1;
            case (sel_n)
                6'b111110: begin seen_digits[0] = 1'b1; if (seg_n !== 8'b1_0010010) errors = errors + 1; end // '5' no DP
                6'b111101: begin seen_digits[1] = 1'b1; if (seg_n !== 8'b1_1111000) errors = errors + 1; end // '7' no DP
                6'b111011: begin seen_digits[2] = 1'b1; if (seg_n !== 8'b0_0010000) errors = errors + 1; end // '9.' with DP
                6'b110111: begin seen_digits[3] = 1'b1; if (seg_n !== 8'b1_0011001) errors = errors + 1; end // '4' no DP
                6'b101111: begin seen_digits[4] = 1'b1; if (seg_n !== 8'b0_1111001) errors = errors + 1; end // '1.' with DP
                6'b011111: begin seen_digits[5] = 1'b1; if (seg_n !== 8'b1_1000110) errors = errors + 1; end // 'C' no DP
                default: begin $display("FAIL: Illegal sel_n=%b", sel_n); errors = errors + 1; end
            endcase
        end
        if (seen_digits !== 6'b111111) begin
            $display("FAIL: Not all 6 digits scanned: %b", seen_digits);
            errors = errors + 1;
        end

        // 4. Verify buzzer beep (active-low for 6 cycles) & mute override
        if (buzzer_n !== 1'b1) begin $display("FAIL: Buzzer not idle high"); errors = errors + 1; end
        @(negedge clk); beep_trig = 1'b1;
        @(posedge clk); #1;
        @(negedge clk); beep_trig = 1'b0;
        if (buzzer_n !== 1'b0) begin $display("FAIL: Buzzer did not assert low on trigger"); errors = errors + 1; end
        repeat (6) @(posedge clk);
        #1;
        if (buzzer_n !== 1'b1) begin $display("FAIL: Buzzer did not return high after BEEP_CYCLES"); errors = errors + 1; end

        // Mute check
        @(negedge clk); beep_mute = 1'b1; beep_trig = 1'b1;
        @(posedge clk); #1;
        @(negedge clk); beep_trig = 1'b0;
        if (buzzer_n !== 1'b1) begin $display("FAIL: Buzzer sounded while muted"); errors = errors + 1; end

        if (errors == 0) begin
            $display("PASS: tb_console verified key_debounce, seg7_panel (C1.49.75), and buzzer_beep.");
        end else begin
            $display("FAIL: tb_console detected %0d error(s).", errors);
        end

        $finish;
    end

endmodule
