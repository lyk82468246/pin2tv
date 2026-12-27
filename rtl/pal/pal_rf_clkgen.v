// =============================================================================
// Module: pal_rf_clkgen
// Project: pin2tv (Milestone 1 — 0 ppm PAL-D DS-1 Clock Tree)
// Device: Xilinx Spartan-6 xc6slx9-2ftg256 (Strict Verilog-2001)
// Architecture:
//   50.000 MHz (T8)
//     -> IBUFG -> DCM_CLKGEN (M=199, D=100) -> BUFG -> 99.500000 MHz (0 ppm)
//     -> PLL_ADV (VCO = 796.000 MHz)
//          ├── CLKOUT0 (div 2 = 398.000 MHz) -> BUFPLL (DIVIDE=4) -> ioclk + serdesstrobe
//          └── CLKOUT1 (div 8 =  99.500 MHz) -> BUFG              -> clk_sys (logic & CLKDIV)
// =============================================================================

`timescale 1ns / 1ps

module pal_rf_clkgen (
    input  wire sys_clk,         // 50 MHz board crystal (T8)
    input  wire sys_rst_n,       // Active-low push-button reset (L3)
    output wire clk_sys,         // 99.500 MHz global logic & OSERDES2 CLKDIV
    output wire ioclk,           // 398.000 MHz BUFPLL high-speed OSERDES2 CLK0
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

    // -------------------------------------------------------------------------
    // Stage 1: Input clock buffer
    // -------------------------------------------------------------------------
    IBUFG u_ibufg_sys_clk (
        .I (sys_clk),
        .O (clk_50m_ibufg)
    );

    // -------------------------------------------------------------------------
    // Stage 2: DCM_CLKGEN exact rational synthesis (50 MHz * 199 / 100 = 99.5 MHz)
    // -------------------------------------------------------------------------
    DCM_CLKGEN #(
        .CLKFXDV_DIVIDE  (2),
        .CLKFX_DIVIDE    (100),
        .CLKFX_MD_MAX    (2.0),
        .CLKFX_MULTIPLY  (199),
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

    // -------------------------------------------------------------------------
    // Stage 3: PLL_ADV (99.5 MHz * 8 = 796.0 MHz VCO -> 398.0 MHz & 99.5 MHz)
    // Using COMPENSATION="INTERNAL" allows independent CMT placement adjacent to Bank 1.
    // -------------------------------------------------------------------------
    PLL_ADV #(
        .BANDWIDTH             ("OPTIMIZED"),
        .CLKIN1_PERIOD         (10.050),
        .CLKIN2_PERIOD         (10.050),
        .CLKFBOUT_MULT         (8),
        .CLKFBOUT_PHASE        (0.0),
        .DIVCLK_DIVIDE         (1),
        .CLKOUT0_DIVIDE        (2),     // 398.000 MHz -> BUFPLL
        .CLKOUT0_DUTY_CYCLE    (0.5),
        .CLKOUT0_PHASE         (0.0),
        .CLKOUT1_DIVIDE        (8),     //  99.500 MHz -> BUFG (clk_sys)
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

    // -------------------------------------------------------------------------
    // Stage 4: BUFPLL for 4:1 SDR OSERDES2 high-speed I/O clocking (398 MHz)
    // -------------------------------------------------------------------------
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

    // -------------------------------------------------------------------------
    // Stage 5: Synchronized reset release in clk_sys (99.5 MHz) domain
    // -------------------------------------------------------------------------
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
