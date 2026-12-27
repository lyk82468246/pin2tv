// =============================================================================
// Module: pal_rf_clkgen
// Project: pin2tv (0 ppm Spartan-6 RF Clock Tree — Parameterized for VHF & UHF)
// Device: Xilinx Spartan-6 xc6slx9-2ftg256 (Strict Verilog-2001)
// Presets:
//   - VHF DS-1 (pal_mono, defaults):
//       50 MHz -> DCM_CLKGEN (199/100) = 99.500 MHz
//       -> PLL_ADV (x8 = 796 MHz VCO) -> 398.000 MHz (BUFPLL) + 99.500 MHz (BUFG)
//   - UHF DS-13 (pal_uhf):
//       50 MHz -> DCM_CLKGEN (29/25) = 58.000 MHz
//       -> PLL_ADV (x13 = 754 MHz VCO) -> 377.000 MHz (BUFPLL) + 94.250 MHz (BUFG)
// =============================================================================

`timescale 1ns / 1ps

module pal_rf_clkgen #(
    parameter integer DCM_M            = 199,
    parameter integer DCM_D            = 100,
    parameter real    DCM_MD_MAX       = 2.0,
    parameter integer PLL_MULT         = 8,
    parameter real    PLL_CLKIN_PERIOD = 10.050
) (
    input  wire sys_clk,         // 50 MHz board crystal (T8)
    input  wire sys_rst_n,       // Active-low push-button reset (L3)
    output wire clk_sys,         // Logic & OSERDES2 CLKDIV clock (BUFG)
    output wire ioclk,           // High-speed 4x OSERDES2 CLK0 (BUFPLL)
    output wire serdesstrobe,    // BUFPLL 4:1 load strobe for OSERDES2 IOCE
    output wire all_locked,      // dcm_locked & pll_locked & bufpll_locked
    output wire sys_rst_sync_n   // Synchronized active-low reset in clk_sys domain
);

    wire clk_50m_ibufg;
    wire dcm_clkfx;
    wire dcm_clkfx_bufg;
    wire dcm_locked;

    wire pll_clkfb;
    wire pll_clkout0;
    wire pll_clkout1;
    wire pll_locked;

    wire bufpll_locked;

    // Stage 1: Input clock buffer
    IBUFG u_ibufg_sys_clk (
        .I (sys_clk),
        .O (clk_50m_ibufg)
    );

    // Stage 2: DCM_CLKGEN exact rational synthesis
    DCM_CLKGEN #(
        .CLKFXDV_DIVIDE  (2),
        .CLKFX_DIVIDE    (DCM_D),
        .CLKFX_MD_MAX    (DCM_MD_MAX),
        .CLKFX_MULTIPLY  (DCM_M),
        .CLKIN_PERIOD    (20.0),
        .SPREAD_SPECTRUM ("NONE"),
        .STARTUP_WAIT    ("FALSE")
    ) u_dcm_clkgen (
        .CLKFX      (dcm_clkfx),
        .CLKFX180   (),
        .CLKFXDV    (),
        .LOCKED     (dcm_locked),
        .PROGDONE   (),
        .STATUS     (),
        .CLKIN      (clk_50m_ibufg),
        .FREEZEDCM  (1'b0),
        .PROGCLK    (1'b0),
        .PROGDATA   (1'b0),
        .PROGEN     (1'b0),
        .RST        (~sys_rst_n)
    );

    BUFG u_bufg_dcm_fx (
        .I (dcm_clkfx),
        .O (dcm_clkfx_bufg)
    );

    // Stage 3: PLL_ADV with LOW bandwidth to maximally filter DCM_CLKGEN jitter
    PLL_ADV #(
        .BANDWIDTH             ("LOW"),
        .CLKIN1_PERIOD         (PLL_CLKIN_PERIOD),
        .CLKIN2_PERIOD         (PLL_CLKIN_PERIOD),
        .CLKFBOUT_MULT         (PLL_MULT),
        .CLKFBOUT_PHASE        (0.0),
        .DIVCLK_DIVIDE         (1),
        .CLKOUT0_DIVIDE        (2),     // 4x clk_sys -> BUFPLL
        .CLKOUT0_DUTY_CYCLE    (0.5),
        .CLKOUT0_PHASE         (0.0),
        .CLKOUT1_DIVIDE        (8),     // 1x clk_sys -> BUFG
        .CLKOUT1_DUTY_CYCLE    (0.5),
        .CLKOUT1_PHASE         (0.0),
        .CLKOUT2_DIVIDE        (8),
        .CLKOUT3_DIVIDE        (8),
        .CLKOUT4_DIVIDE        (8),
        .CLKOUT5_DIVIDE        (8),
        .COMPENSATION          ("INTERNAL"),
        .REF_JITTER            (0.050),
        .RESET_ON_LOSS_OF_LOCK ("FALSE"),
        .SIM_DEVICE            ("SPARTAN6")
    ) u_pll_adv (
        .CLKFBDCM  (),
        .CLKFBOUT  (pll_clkfb),
        .CLKOUT0   (pll_clkout0),
        .CLKOUT1   (pll_clkout1),
        .CLKOUT2   (),
        .CLKOUT3   (),
        .CLKOUT4   (),
        .CLKOUT5   (),
        .CLKOUTDCM0(),
        .CLKOUTDCM1(),
        .CLKOUTDCM2(),
        .CLKOUTDCM3(),
        .CLKOUTDCM4(),
        .CLKOUTDCM5(),
        .DO        (),
        .DRDY      (),
        .LOCKED    (pll_locked),
        .CLKFBIN   (pll_clkfb),
        .CLKIN1    (dcm_clkfx_bufg),
        .CLKIN2    (1'b0),
        .CLKINSEL  (1'b1),
        .DADDR     (5'b00000),
        .DCLK      (1'b0),
        .DEN       (1'b0),
        .DI        (16'h0000),
        .DWE       (1'b0),
        .REL       (1'b0),
        .RST       (~dcm_locked)
    );

    BUFG u_bufg_clk_sys (
        .I (pll_clkout1),
        .O (clk_sys)
    );

    // Stage 4: BUFPLL for 4:1 SDR OSERDES2 high-speed I/O clocking
    BUFPLL #(
        .DIVIDE      (4),
        .ENABLE_SYNC ("TRUE")
    ) u_bufpll (
        .IOCLK        (ioclk),
        .LOCK         (bufpll_locked),
        .SERDESSTROBE (serdesstrobe),
        .GCLK         (clk_sys),
        .LOCKED       (pll_locked),
        .PLLIN        (pll_clkout0)
    );

    assign all_locked = dcm_locked & pll_locked & bufpll_locked;

    // Stage 5: Synchronized reset release in clk_sys domain
    reg [3:0] rst_pipe;
    wire      rst_async_n;

    assign rst_async_n = sys_rst_n & all_locked;

    always @(posedge clk_sys or negedge rst_async_n) begin
        if (!rst_async_n) begin
            rst_pipe <= 4'b0000;
        end else begin
            rst_pipe <= {rst_pipe[2:0], 1'b1};
        end
    end

    assign sys_rst_sync_n = rst_pipe[3];

endmodule
