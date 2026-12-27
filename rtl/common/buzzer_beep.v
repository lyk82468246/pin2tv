// =============================================================================
// Module: buzzer_beep
// Project: pin2tv (Milestone 1 — AX309 Active-Low Buzzer Driver)
// Standard: Strict Verilog-2001 (Spartan-6 ISE 14.7)
// Hardware Verified (docs/AX309_UG.pdf pp. 27-28):
//   - BUZZER pin J11 drives PNP 9012 transistor Q7 via jumper CB1
//   - Active-low: buzzer_n = 0 => sound ON, buzzer_n = 1 => silent
//   - Default BEEP_CYCLES = 3,980,000 (40 ms @ 99.5 MHz)
// =============================================================================

`timescale 1ns / 1ps

module buzzer_beep #(
    parameter BEEP_CYCLES = 3980000
) (
    input  wire clk,
    input  wire rst_n,
    input  wire trigger,   // 1-cycle active-high trigger pulse
    input  wire mute,      // 1 = muted (immediately silences output)
    output reg  buzzer_n   // Active-low buzzer drive (J11)
);

    localparam [22:0] CNT_INIT = BEEP_CYCLES - 1;

    reg [22:0] cnt;
    reg        active;

    always @(posedge clk) begin
        if (!rst_n) begin
            cnt      <= 23'd0;
            active   <= 1'b0;
            buzzer_n <= 1'b1;
        end else if (mute) begin
            cnt      <= 23'd0;
            active   <= 1'b0;
            buzzer_n <= 1'b1;
        end else begin
            if (trigger) begin
                cnt      <= CNT_INIT;
                active   <= 1'b1;
                buzzer_n <= 1'b0;
            end else if (active) begin
                if (cnt == 23'd0) begin
                    active   <= 1'b0;
                    buzzer_n <= 1'b1;
                end else begin
                    cnt      <= cnt - 23'd1;
                    buzzer_n <= 1'b0;
                end
            end else begin
                buzzer_n <= 1'b1;
            end
        end
    end

endmodule
