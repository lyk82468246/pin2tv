// =============================================================================
// Testbench: tb_blinky
// Project: pin2tv (Milestone 0 — Self-Checking Simulation)
// Standard: Strict Verilog-2001
// =============================================================================

`timescale 1ns / 1ps

module tb_blinky;

    localparam STEP_CYCLES = 4;
    localparam CLK_HALF_NS = 10; // 50 MHz (20 ns period)

    reg        sys_clk;
    reg        sys_rst_n;
    wire [3:0] led;

    integer    errors;
    integer    step_idx;
    reg  [3:0] expected_led;

    blinky_top #(
        .STEP_CYCLES(STEP_CYCLES)
    ) dut (
        .sys_clk   (sys_clk),
        .sys_rst_n (sys_rst_n),
        .led       (led)
    );

    // 50 MHz clock generator
    initial sys_clk = 1'b0;
    always #CLK_HALF_NS sys_clk = ~sys_clk;

`ifdef DUMP_VCD
    initial begin
        $dumpfile("tb_blinky.vcd");
        $dumpvars(0, tb_blinky);
    end
`endif

    // Helper task: wait N rising clock edges and sample after NBA update
    task wait_cycles;
        input integer n;
        integer k;
        begin
            for (k = 0; k < n; k = k + 1) begin
                @(posedge sys_clk);
            end
            #1;
        end
    endtask

    initial begin
        errors = 0;
        sys_rst_n = 1'b0;

        // 1. Verify reset state
        wait_cycles(3);
        if (led !== 4'b0001) begin
            $display("FAIL: Expected led=4'b0001 during reset, got %b at t=%0t", led, $time);
            errors = errors + 1;
        end

        // 2. Release reset (async) and wait for 2-FF reset synchronizer (2 edges)
        //    Edge 1: rst_sync_n -> 2'b01 (rst_n=0, cnt/led still in reset)
        //    Edge 2: rst_sync_n -> 2'b11 (rst_n=0 sampled before edge, cnt/led still in reset)
        //    Edge 3: rst_n=1 sampled, cnt=0 -> 1 (first active cycle)
        @(negedge sys_clk);
        sys_rst_n = 1'b1;
        wait_cycles(2);

        if (led !== 4'b0001) begin
            $display("FAIL: Expected led=4'b0001 right after reset release, got %b at t=%0t", led, $time);
            errors = errors + 1;
        end

        // 3. Verify 8 consecutive steps (2 full 4-LED rotations)
        expected_led = 4'b0001;
        for (step_idx = 0; step_idx < 8; step_idx = step_idx + 1) begin
            // During the first (STEP_CYCLES - 1) active edges, led must remain steady
            wait_cycles(STEP_CYCLES - 1);
            if (led !== expected_led) begin
                $display("FAIL: Step %0d premature change: expected %b, got %b at t=%0t",
                         step_idx, expected_led, led, $time);
                errors = errors + 1;
            end

            // On the STEP_CYCLES-th edge, led must rotate left by 1
            expected_led = {expected_led[2:0], expected_led[3]};
            wait_cycles(1);
            if (led !== expected_led) begin
                $display("FAIL: Step %0d rotation mismatch: expected %b, got %b at t=%0t",
                         step_idx, expected_led, led, $time);
                errors = errors + 1;
            end
        end

        // 4. Verify mid-run reset returns led immediately to 4'b0001
        @(negedge sys_clk);
        sys_rst_n = 1'b0;
        wait_cycles(2);
        if (led !== 4'b0001) begin
            $display("FAIL: Mid-run reset failed: expected 4'b0001, got %b at t=%0t", led, $time);
            errors = errors + 1;
        end

        if (errors == 0) begin
            $display("PASS: tb_blinky completed with 0 errors (2 full rotations + reset checks verified).");
        end else begin
            $display("FAIL: tb_blinky completed with %0d error(s).", errors);
        end

        $finish;
    end

endmodule
