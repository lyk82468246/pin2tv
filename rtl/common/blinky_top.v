// =============================================================================
// Module: blinky_top
// Project: pin2tv (Milestone 0 — ALINX AX309 Hardware Handshake)
// Target: Xilinx Spartan-6 xc6slx9-2ftg256 (ISE 14.7, Strict Verilog-2001)
// Description:
//   50 MHz chasing LED controller with 2-FF reset synchronizer.
//   Default STEP_CYCLES = 12,500,000 => 0.25 s per LED step (1.0 s full cycle).
// =============================================================================

`timescale 1ns / 1ps

module blinky_top #(
    parameter STEP_CYCLES = 12500000
) (
    input  wire       sys_clk,    // 50 MHz crystal oscillator (T8)
    input  wire       sys_rst_n,  // Active-low push-button reset (L3)
    output reg  [3:0] led         // Active-high LEDs (P4, N5, P5, M6)
);

    // -------------------------------------------------------------------------
    // Reset synchronizer: asynchronous assert, synchronous de-assert
    // -------------------------------------------------------------------------
    reg  [1:0] rst_sync_n;
    wire       rst_n;

    always @(posedge sys_clk or negedge sys_rst_n) begin
        if (!sys_rst_n) begin
            rst_sync_n <= 2'b00;
        end else begin
            rst_sync_n <= {rst_sync_n[0], 1'b1};
        end
    end

    assign rst_n = rst_sync_n[1];

    // -------------------------------------------------------------------------
    // Cycle counter & chasing LED shift register
    // -------------------------------------------------------------------------
    localparam [23:0] CNT_MAX = STEP_CYCLES - 1;

    reg [23:0] cnt;

    always @(posedge sys_clk) begin
        if (!rst_n) begin
            cnt <= 24'd0;
            led <= 4'b0001;
        end else begin
            if (cnt == CNT_MAX) begin
                cnt <= 24'd0;
                led <= {led[2:0], led[3]};
            end else begin
                cnt <= cnt + 24'd1;
            end
        end
    end

endmodule
