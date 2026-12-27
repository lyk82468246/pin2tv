// =============================================================================
// Module: key_debounce
// Project: pin2tv (Milestone 1 — Console Peripherals)
// Standard: Strict Verilog-2001 (Spartan-6 ISE 14.7)
// Description:
//   Multi-channel active-low push-button synchronizer and debouncer.
//   Default DEBOUNCE_CYCLES = 1,990,000 (~20 ms @ 99.5 MHz).
//   Outputs debounced active-high state and 1-cycle press pulse per key.
// =============================================================================

`timescale 1ns / 1ps

module key_debounce #(
    parameter NUM_KEYS        = 4,
    parameter DEBOUNCE_CYCLES = 1990000
) (
    input  wire                clk,
    input  wire                rst_n,
    input  wire [NUM_KEYS-1:0] key_n,      // Active-low raw push-button inputs
    output reg  [NUM_KEYS-1:0] key_state,  // Active-high debounced state (1 = pressed)
    output reg  [NUM_KEYS-1:0] key_press   // 1-cycle active-high pulse on press edge
);

    localparam [21:0] CNT_MAX = DEBOUNCE_CYCLES - 1;

    reg [NUM_KEYS-1:0] sync_0;
    reg [NUM_KEYS-1:0] sync_1;

    // 2-FF input synchronizer (idle high for active-low buttons)
    always @(posedge clk) begin
        if (!rst_n) begin
            sync_0 <= {NUM_KEYS{1'b1}};
            sync_1 <= {NUM_KEYS{1'b1}};
        end else begin
            sync_0 <= key_n;
            sync_1 <= sync_0;
        end
    end

    genvar i;
    generate
        for (i = 0; i < NUM_KEYS; i = i + 1) begin : gen_key
            reg [21:0] cnt;
            wire       raw_pressed;

            assign raw_pressed = ~sync_1[i];

            always @(posedge clk) begin
                if (!rst_n) begin
                    cnt          <= 22'd0;
                    key_state[i] <= 1'b0;
                    key_press[i] <= 1'b0;
                end else begin
                    key_press[i] <= 1'b0;
                    if (raw_pressed == key_state[i]) begin
                        cnt <= 22'd0;
                    end else if (cnt == CNT_MAX) begin
                        cnt          <= 22'd0;
                        key_state[i] <= raw_pressed;
                        if (raw_pressed) begin
                            key_press[i] <= 1'b1;
                        end
                    end else begin
                        cnt <= cnt + 22'd1;
                    end
                end
            end
        end
    endgenerate

endmodule
