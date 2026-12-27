# pin2tv

> **Single-Pin FPGA RF Television Transmitter on ALINX AX309 (Spartan-6 `xc6slx9-2ftg256`)**
>
> 致敬 Fabrice Bellard：仅用一块闲置的 **ALINX AX309 (Spartan-6 LX9)** 开发板与**单根数字 GPIO 引脚**，从零构建模拟 **PAL-D/K** 与国标数字电视 **DTMB** 射频发射实验平台。

---

> [!CAUTION]
> ### 射频安全与无线电合规红线 / RF Safety & Regulatory Warning
> - **严禁直接接天线进行空口发射！** 3.3 V 数字方波引脚包含极强的奇次/偶次谐波，直连天线不仅可能干扰合法无线电业务（航空、广播、通信等），触犯无线电管理法规，还会带来不可控的 EMI 风险。
> - **所有实测必须采用“有线闭环衰减直连”方案**：
>   ```text
>   AX309 GPIO（板载 33 Ω 串联电阻）
>       ──▶ 隔直电容（如 100 nF 陶瓷电容）
>       ──▶ 30~40 dB 电阻衰减器（推荐 75 Ω 匹配网络）
>       ──▶ 屏蔽 75 Ω 同轴线
>       ──▶ 电视机 / 频谱仪 / 采集棒 RF 输入口
>   ```
> - 串联隔直电容与 30~40 dB 衰减器同时保护电视机高频头（Tuner）避免过载饱和损坏，并确保信号严格局限在屏蔽线缆内部。
> - **DO NOT connect an antenna for over-the-air transmission.** Always connect via a **DC-blocking capacitor + 30–40 dB resistive attenuator + shielded 75 Ω coax** directly into your TV RF input or test instrument.

---

## 1. 项目愿景 / Vision

- **第一阶段（当前主攻）— 模拟 PAL-D/K 全链路**：
  - **M0**：硬件握手工程 `blinky`（无头 ISE 14.7 CLI 流程 + 自检仿真 + AX309 板卡验证）
  - **M1**：49.75 MHz（中国有线/开路 VHF-L DS-1 频道）单引脚黑白 PAL-D 测试图
  - **M2**：1-bit 带通 Δ-Σ 调制彩色 PAL-D/K（4.43361875 MHz 副载波 + 6.5 MHz FM 伴音）
  - **M3**：板载 32 MB SDRAM 帧缓存 + SPI MicroSD 短片/动画回放
  - **M4**：JTAG (`BSCAN_SPARTAN6`) + 轻量硬件编解码实时动态音视频推流
- **第二阶段（远期探索）— 国标数字电视 DTMB (GB 20600-2006)**：
  - **M5**：PC 端 Python 离线 DTMB 调制 + 高阶带通 Δ-Σ 1-bit 码流生成与仿真验证
  - **M6**：32 MB SDRAM 环形回放 1-bit DTMB 射频流，在 VHF-H（171 MHz）或奈奎斯特镜像 UHF（474 MHz）频道上被普通国标数字电视机锁定解码

详细技术拆解与验收标准请参阅 [ROADMAP.md](ROADMAP.md)，开发规范与硬件约束请参阅 [AGENTS.md](AGENTS.md)。

---

## 2. 目标硬件 / Target Hardware

| 项目 | 规格 |
| --- | --- |
| 开发板 | ALINX AX309 |
| FPGA 器件 | Xilinx Spartan-6 `xc6slx9-2ftg256` (5,720 LUTs / 32×18Kb BRAM / 16 DSP48A1) |
| 系统时钟 | 50 MHz 晶振 (`T8`) |
| 内存与存储 | 32 MB SDRAM (`W9825G6KH`), 16 Mbit SPI Flash (`M25P16`), SPI MicroSD 卡槽 |
| 扩展 IO | 2 组 40-pin 3.3 V 排针（每根扩展 IO 板载 33 Ω 串联保护电阻） |
| 综合工具链 | Windows 11 原生 **Xilinx ISE Design Suite 14.7**（全命令行无头模式，无 `.xise` 工程） |

---

## 3. 目录结构 / Repository Layout

```text
pin2tv/
├── AGENTS.md          # 工程铁律、芯片资源上限、已核实引脚表与 CLI SOP
├── README.md          # 项目简介、安全红线与快速开始
├── ROADMAP.md         # M0–M6 完整里程碑拆解与验收标准
├── constraints/       # ISE .ucf 引脚与时序约束文件
├── docs/              # 硬件手册（如 AX309_UG.pdf）与设计笔记
├── rtl/
│   ├── common/        # 通用可综合 Verilog-2001 模块（blinky、复位同步、SDRAM、JTAG 等）
│   └── pal/           # PAL-D/K 时序、测试图、带通 Δ-Σ 与 OSERDES2 发射模块
├── scripts/           # PowerShell 无头构建（build.ps1）、仿真（sim.ps1）、烧录（flash.ps1）
├── sim/               # 自检 Verilog-2001 Testbench（带 PASS/FAIL 断言）
├── sw/                # 上位机 Python 工具（离线调制、码流生成、JTAG 推流等）
└── build/             # 所有综合、布局布线、仿真临时与输出产物（已被 .gitignore 忽略）
```

---

## 4. 快速开始 / Quick Start (Windows 11 + PowerShell)

### 4.1 环境要求 / Prerequisites
- **必需**：Xilinx ISE Design Suite 14.7（默认路径 `C:\Xilinx\14.7\ISE_DS`）
- **推荐**：
  - `iverilog` + `vvp`（轻量快速 Verilog-2001 仿真，配合 `scripts/sim.ps1` 运行自检 Testbench）
  - `openFPGALoader`（命令行一键下载 `.bit` 到 AX309 SRAM）
  - `Python 3.10+`（用于后续上位机脚本与离线 DSP 验证）

### 4.2 运行自检仿真 / Run Simulation
```powershell
.\scripts\sim.ps1 -Testbench tb_blinky
```

### 4.3 无头全流程构建比特流 / Headless Build (`xst` → `bitgen`)
```powershell
.\scripts\build.ps1 -Target blinky
```
构建成功后，所有中间文件均隔离在 `build\blinky\` 下，终端会自动打印 **LUT / BRAM / DSP48A1 资源使用率** 与 **Timing Score**，最终比特流位于 `build\blinky\blinky.bit`。

### 4.4 一键烧录到 AX309 SRAM / Flash Bitstream
```powershell
.\scripts\flash.ps1 -Target blinky
```
自动检测烧录后端：优先使用 `openFPGALoader`，若未安装则自动调用 ISE 14.7 原生无头 **`impact.exe -batch`**（支持 Digilent JTAG-HS1/HS2/HS3 与 Xilinx Platform Cable USB），零额外依赖一键下载到 AX309 SRAM。

---

## 5. License

TBD (Open-Source Hardware / MIT or Apache-2.0 — to be finalized alongside first public release).
