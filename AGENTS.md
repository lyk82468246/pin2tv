# AGENTS.md — `pin2tv` Engineering Rules & SOP

This document defines the mandatory engineering rules, hardware constraints, and verification SOP for all human contributors and AI agents working on `pin2tv`.

---

## 1. Project Mission & Target Platform

- **Project**: `pin2tv` — Single-pin RF television transmitter on an FPGA (inspired by Fabrice Bellard).
  - **Phase 1 (Current)**: Analog **PAL-D/K** (VHF-L DS-1 @ 49.75 MHz monochrome test card → 1-bit bandpass Δ-Σ color + 6.5 MHz FM audio → onboard SDRAM framebuffer / SD short clips → JTAG + lightweight hardware codec real-time A/V).
  - **Phase 2 (Long-term)**: **DTMB (GB 20600-2006)** offline-modulated 1-bit bandpass Δ-Σ stream played back in a ring buffer from onboard 32 MB SDRAM (VHF-H 171 MHz or Nyquist-image UHF 474 MHz).
- **Board**: **ALINX AX309**
- **Device**: Xilinx Spartan-6 **`xc6slx9-2ftg256`**
  - Clock: 50 MHz crystal oscillator (`T8`)
  - SDRAM: 32 MB Winbond `W9825G6KH` (16-bit)
  - SPI Flash: 16 Mbit `M25P16`
  - Storage: SPI MicroSD card slot
  - Indicators: 4 active-high LEDs
  - Expansion: Two 40-pin 3.3 V headers (each expansion I/O has a series 33 Ω protection resistor on the board)
- **Toolchain**: **Xilinx ISE Design Suite 14.7** (Windows 11 native, default root `C:\Xilinx\14.7\ISE_DS`), **100% Headless CLI flow** (`scripts/build.ps1`).
  - **NEVER** create or commit ISE GUI `.xise` project files.

---

## 2. Spartan-6 Resource Budget (`xc6slx9-2ftg256`)

Always monitor utilization after every `map` / `par` run and respect the hard device limits:

| Resource | Available (`xc6slx9`) | Notes |
| --- | ---: | --- |
| Slice LUTs | 5,720 | Keep PAL baseband + Δ-Σ lean to leave room for SDRAM/JTAG |
| Slice Registers (FFs) | 11,440 | Pipeline aggressively to close timing |
| 18 Kb Block RAM (RAMB16BWER / RAMB8BWER) | 32 (576 Kb) | Conserve for line buffers, FIFOs, and color/font LUTs |
| DSP48A1 | 16 | Prioritize for NCO/DDS, subcarrier/audio modulation, filters |
| CMT (DCM + PLL) | 2 CMTs (4 DCMs, 2 PLLs) | Plan clock tree carefully (`DCM_CLKGEN` + `PLL_ADV` + `BUFPLL`) |

---

## 3. Non-Negotiable Engineering Rules

### Rule 1 — Strict Verilog-2001 & Spartan-6 Primitives Only
- All synthesizable RTL **MUST** be strict **Verilog-2001** (`.v`).
- **FORBIDDEN** SystemVerilog constructs (`logic`, `always_ff`, `always_comb`, `enum`, `typedef`, `struct`, `interface`, `package`, `localparam` inside port lists if unsupported by XST, etc.) — ISE `xst` will reject or mis-synthesize them.
- **ONLY** use **Spartan-6 primitives**: `DCM_CLKGEN`, `DCM_SP`, `PLL_ADV`, `BUFPLL`, `BUFG`, `BUFGMUX`, `OSERDES2`, `ODDR2`, `IODELAY2`, `BSCAN_SPARTAN6`, `RAMB16BWER`, `RAMB8BWER`, `DSP48A1`, etc.
- **FORBIDDEN**: Any Xilinx 7-Series / UltraScale / Vivado primitives (`MMCME2_ADV`, `PLLE2_ADV`, `OSERDESE2`, `ODDR`, `BUFR`, `BSCANE2`) or `.xdc` constraint files.
- All constraints **MUST** use ISE `.ucf` syntax under `constraints/`.

### Rule 2 — Never Guess Pin Assignments
- Never invent or guess pin locations. Any newly added pin (SDRAM, MicroSD, expansion header, buttons, UART, etc.) **MUST** be verified directly against [`docs/AX309_UG.pdf`](docs/AX309_UG.pdf) before being added to any `.ucf` file and documented in the table below.
- **Verified AX309 Pin Table**:

| Signal | Pin | IOSTANDARD | Polarity / Notes | Status |
| --- | --- | --- | --- | --- |
| `sys_clk` | `T8` | `LVCMOS33` | 50 MHz oscillator input | Verified |
| `sys_rst_n` | `L3` | `LVCMOS33` | Active-low push-button reset | Verified |
| `led[0]` | `P4` | `LVCMOS33` | Active-high LED 0 | Verified |
| `led[1]` | `N5` | `LVCMOS33` | Active-high LED 1 | Verified |
| `led[2]` | `P5` | `LVCMOS33` | Active-high LED 2 | Verified |
| `led[3]` | `M6` | `LVCMOS33` | Active-high LED 3 | Verified |
| `rf_out` (candidate) | `K16` | `LVCMOS33` | J2 Pin 3 (adjacent to J2 Pin 1 GND; 33 Ω series R on board) | Candidate — re-verify in `docs/AX309_UG.pdf` before M1 |

### Rule 3 — Build Isolation & Clean Repository
- ISE CLI tools generate dozens of temporary/intermediate files (`_xmsgs`, `xst`, `.ngc`, `.ngd`, `.ncd`, `.pcf`, `.twr`, `.par`, `.mrp`, `.bgn`, `.drc`, `.pad`, `xlnx_auto_0_xdb`, `iseconfig`, etc.).
- **ALL** build, synthesis, place-and-route, timing, bitstream, and simulation outputs **MUST** be written exclusively inside `build/` (specifically `build/<target>/` and `build/sim/<tb>/`).
- **NEVER** pollute `rtl/`, `sim/`, `constraints/`, `scripts/`, or the repository root with build or simulation artifacts.

### Rule 4 — Verification-First Workflow
- Every RTL change **MUST** be verified before reporting completion:
  1. Run self-checking simulation (`scripts/sim.ps1 -Testbench <name>`) with explicit `PASS`/`FAIL` assertions (do not rely on manual waveform inspection alone).
  2. Run the full headless ISE CLI build (`scripts/build.ps1 -Target <name>`), executing all 6 stages:
     `xst` → `ngdbuild` → `map` → `par` → `trce` → `bitgen`.
  3. Inspect errors, warnings (especially inferred latches, unconnected ports, unconstrained paths, CDC warnings), resource utilization (`LUT` / `BRAM` / `DSP48A1`), and static timing analysis.
  4. **Timing Score MUST be `0`** (`All constraints were met`).

### Rule 5 — RF Safety & Regulatory Compliance (Hard Red Line)
- **NEVER** connect an open antenna directly to the FPGA GPIO pin for over-the-air high-power or unshielded broadcasting. A square-wave 3.3 V LVCMOS pin produces rich odd/even harmonics across VHF/UHF/airband/cellular spectrum and violates radio regulations.
- **ALL** testing **MUST** use a **wired closed-loop coaxial path** directly into a TV/receiver RF tuner input:
  ```
  FPGA GPIO (33 Ω on-board) ──▶ DC-blocking capacitor (e.g. 100 nF) ──▶ 30–40 dB resistive attenuator (75 Ω / 50 Ω) ──▶ shielded 75 Ω coax ──▶ TV RF IN
  ```
- This prevents both spectrum interference and RF front-end overload/damage to the television tuner. Every user-facing document must prominently include this safety notice.

---

## 4. Standard Operating Procedures (CLI)

### Headless Synthesis & Bitstream Build
```powershell
.\scripts\build.ps1 -Target blinky
```
- Automatically loads `C:\Xilinx\14.7\ISE_DS\settings64.bat`.
- Generates `.prj` and `.xst` inside `build\<target>\` and executes `xst`, `ngdbuild`, `map`, `par`, `trce`, `bitgen` with working directory inside `build\<target>\`.
- Stops immediately on any non-zero exit code and highlights errors.
- Prints a post-build summary of **Slice LUTs, Registers, BRAMs, DSP48A1s, Timing Score**, and `.bit` path.

### Simulation
```powershell
.\scripts\sim.ps1 -Testbench tb_blinky
```
- Uses `iverilog` (`-g2001 -Wall`) + `vvp` when available; if missing, prints clear Windows 11 installation guidance.
- All simulation intermediates and optional `.vcd` files go to `build\sim\<testbench>\`.

### FPGA Programming (SRAM)
```powershell
.\scripts\flash.ps1 -Target blinky
```
- Automatically uses `openFPGALoader` if installed, or falls back seamlessly to headless **Xilinx ISE 14.7 `impact.exe -batch`** (default `digilent_plugin` for Digilent JTAG-HS1/HS2/HS3, or `-ImpactCable auto` for Xilinx Platform Cable USB) to load `build\<target>\<target>.bit` into AX309 SRAM.

---

## 5. Directory Structure Convention

```text
pin2tv/
├── AGENTS.md          # Engineering rules & agent SOP (this file)
├── README.md          # Bilingual overview, quick start & RF safety warning
├── ROADMAP.md         # M0–M6 milestone plan & acceptance criteria
├── constraints/       # ISE .ucf pin & timing constraints
├── docs/              # Hardware reference docs (AX309_UG.pdf, notes)
├── rtl/
│   ├── common/        # Reusable blocks (reset sync, blinky, SDRAM, JTAG, etc.)
│   └── pal/           # PAL-D/K timing, test card, Δ-Σ modulator, RF serializer
├── scripts/           # Headless PowerShell build, sim, and flash scripts
├── sim/               # Self-checking Verilog-2001 testbenches
├── sw/                # Host-side Python tools (offline Δ-Σ, JTAG streamer, DTMB)
└── build/             # Ignored by git — all ISE & sim artifacts live here
```
