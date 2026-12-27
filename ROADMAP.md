# pin2tv Roadmap (M0 – M6)

本路线图将 `pin2tv` 划分为 **第一阶段：模拟 PAL-D/K 微型广电发射控制台（M0–M4）** 与 **第二阶段：国标数字电视 DTMB（M5–M6）**。目标不仅是用单根 GPIO 发射电视信号，更要**充分利用 ALINX AX309 板载全部外设**（LED、独立按键、6 位七段数码管、蜂鸣器、DS1302 RTC、CP2102 UART、24LC04 EEPROM、VGA 16-bit、32 MB SDRAM、SPI MicroSD、16 Mbit SPI Flash），打造一台“微型广电发射控制台”。

每个里程碑均坚持 **验证优先（Verification-First）**、严格 **Verilog-2001 + Spartan-6 原语** 与 **有线衰减射频安全测试** 原则。

---

## Phase 1: Analog PAL-D/K Single-Pin RF Broadcast Console

### M0 — 硬件握手与无头工具链闭环 (`blinky`) ✅ 已完成
- **目标**：打通 Windows 11 下 Xilinx ISE 14.7 全命令行无头构建链、自检仿真流程与 AX309 硬件下载验证。
- **核心交付**：
  - 工程规范 `AGENTS.md`、文档 `README.md` / `ROADMAP.md`、清洁 `.gitignore`
  - `scripts/build.ps1`（`xst` → `ngdbuild` → `map` → `par` → `trce` → `bitgen` + 资源/时序摘要解析）
  - `scripts/sim.ps1`（支持原生或 WSL `iverilog`+`vvp` 严格 Verilog-2001 仿真）
  - `scripts/flash.ps1`（支持 `openFPGALoader` 与 ISE 无头 `impact.exe -batch` 自动烧录）
  - `rtl/common/blinky_top.v`、`constraints/ax309_blinky.ucf`、`sim/tb_blinky.v`
- **验收状态**：`Timing Score = 0`，真机烧录 `blinky.bit` 通过，4 颗 LED 流水闪烁与 `L3` 复位正常。

---

### M1 — 单引脚 49.75 MHz 黑白 PAL-D 发射机 + 板载控制台前面板 (`pal_mono`)
- **目标**：仅靠单根 GPIO（经板载 33 Ω + 隔直电容 + 30~40 dB 衰减器 + 屏蔽 75 Ω 同轴线）让普通模拟电视机在 **VHF-L DS-1（49.75 MHz 图像载波）** 上稳定锁定并清晰显示 4 种黑白测试图，同时整合板载前面板控制台外设。
- **核心外设利用**：
  - **单引脚 RF 输出**：`J2` 扩展口（优先 `Pin 3 = K16`，紧邻 `Pin 1 = GND`，经 `BUFPLL` 合法性核验）
  - **4 颗 LED**：时钟链锁定、场同步 1 Hz 心跳、RF 发射状态、Δ-Σ 抖动模式状态
  - **4 个独立按键 (`KEY1~KEY4`)**：切换 4 种测试图 / 切换纯 RF-PWM 与 Δ-Σ 抖动模式 / RF 总开关 / 蜂鸣器静音
  - **6 位七段数码管**：常驻显示 `C1 49.75`（或 `rF OFF`），按键时临时弹出 1.5 s 状态提示（`PAt-01`~`04`、`dS- On`/`PUn-On`、`rF  On`/`rF OFF`、`bEEP 1`/`0`）
  - **蜂鸣器 (`J11`)**：40 ms 按键提示音（支持 `KEY4` 静音或拔除 `CB1` 跳帽）
- **核心技术选型**：
  - **0 ppm 时钟树**：`50 MHz` → `DCM_CLKGEN (M=199, D=100)` → `99.500000 MHz` → `PLL_ADV (VCO=796 MHz)` → `CLKOUT0 (398 MHz)` + `BUFPLL (DIVIDE=4)` → 单颗 4:1 SDR `OSERDES2`；`CLKOUT1 (99.5 MHz)` 经 `BUFG` 驱动全部逻辑（每行精确 `6,368` 周期、每半行 `3,184` 周期，行频与载波 0 ppm 锁定）
  - **严格 PAL 625 行 / 50 Hz 隔行扫描**：完整 5 前均衡 + 5 场同步宽槽 + 5 后均衡脉冲与奇偶场半行偏移
  - **双模式 1-bit AM 调制**：模式 0 为 5 档纯 RF-PWM；模式 1 为同步顶恒定 100% 锁定 + 一阶误差扩散 Δ-Σ 抖动平滑灰阶
- **验收标准**：
  - `tb_pal_sync`、`tb_rf_am_mod`、`tb_console` 自检仿真全部 `PASS`，Python FFT 脚本验证 49.75 MHz 载波干净、负极性调幅比例正确
  - `scripts/build.ps1 -Target pal_mono -Clean` 达成 0 Errors、`Timing Score = 0`
  - 电视机在 DS-1（49.75 MHz）稳定锁图，4 种测试图与前面板控制台交互全部正常

---

### M1.5 — 台标时钟、串口字幕机与掉电记忆控制台
- **目标**：进一步整合板载低速精密外设，使单引脚发射机升级为可编程、带实时台标与掉电记忆的微型广播台。
- **核心外设利用**：
  - **DS1302 实时时钟（RTC）**：读取年月日时分秒，在电视画面右上角叠加实时 `HH:MM:SS` 台标 OSD
  - **CP2102 USB 转串口（UART）**：上位机命令行实时修改屏幕底部滚动字幕、网络校时同步 DS1302、在线微调同步/黑/白调制深度与模式
  - **24LC04 I²C EEPROM**：掉电自动保存当前测试图、调制模式、静音设置、自定义字幕与调制参数，上电自动恢复
- **验收标准**：
  - 串口下发字幕与校时后电视画面实时更新，断电重启自动恢复上次配置与准确走时

---

### M2 — 1-bit 带通 Δ-Σ 彩色 PAL-D/K + 6.5 MHz 伴音 + 本地 VGA 监看
- **目标**：升级为完整彩色 PAL-D/K 信号（含色同步 Burst、逐行倒相 V 分量 4.43361875 MHz 彩色副载波）并叠加 **6.5 MHz FM 调频伴音**（56.25 MHz 伴音载波），依然仅从**单根 GPIO 引脚**发射；同时引入 **VGA 16-bit (RGB565)** 作为本地实时监看屏（或 6-bit 模拟中频对比实验口）。
- **核心技术选型**：
  - **PAL 彩色编码**：YUV → 精密相位累加 NCO 生成 $f_{sc} = 4.43361875\text{ MHz}$ 正交载波 + 逐行 $\pm 90^\circ$ V 倒相 + 10 周期色同步脉冲（Burst）
  - **伴音子载波**：$f_a = f_v + 6.5\text{ MHz} = 56.25\text{ MHz}$ FM 调频副载波（最大频偏 ±50 kHz，幅度比图像载波低 10~13 dB）
  - **1-bit 射频合成**：高速带通 Δ-Σ（Bandpass Delta-Sigma）调制器 + `OSERDES2`（400–800 Mbps），将量化噪声推离 48.5–57.0 MHz 频道通带
  - **VGA 本地监看**：复用视频行/帧生成器输出 RGB565 本地监控画面，方便无电视机时直观调试
- **验收标准**：
  - Python + RTL 联合仿真验证频谱在 49.75 MHz（图像）、54.18 MHz（色度边带）、56.25 MHz（伴音）特征准确
  - `Timing Score = 0`，电视机稳定锁色（彩条色相正确）且扬声器清晰播放伴音

---

### M3 — 32 MB SDRAM 乒乓帧缓存 + MicroSD 短片 + SPI Flash 固化与字库
- **目标**：引入板载 **32 MB SDRAM (`HY57V2562GTR` / `W9825G6KH`)** 乒乓双帧缓存、**SPI MicroSD 卡**连续播图/短片回放以及 **16 Mbit SPI Flash (`M25P16`)** 固件固化与 OSD 点阵字库存储。
- **核心技术选型**：
  - **SDRAM 控制器**：轻量级 Verilog-2001 SDRAM 突发控制器（乒乓双缓冲防撕裂 + BRAM 行缓冲异步 FIFO 跨时钟域至视频域）
  - **MicroSD 播放**：SPI 模式顺序读扇区播放 YUV422 / 调色板短片（如 Bad Apple!! / PM5544 高清测试卡）与 PCM 伴音块
  - **SPI Flash**：固化 `.mcs` 配置镜像并在高地址区域存放中英文字库与开机默认静帧
- **验收标准**：
  - SDRAM 读写压力自检通过，无花屏/丢行；MicroSD 连续流畅播放 ≥ 25 fps（隔行 50 场/秒）带伴音短片

---

### M4 — JTAG + 轻量硬件编解码实时动态音视频推流
- **目标**：实现 PC 端实时画面/桌面/视频经 JTAG 实时推送到 AX309，并在电视机上低延迟实时播放动态彩色有声电视节目（可选扩展支持板载 OV5640/OV7670 摄像头接口实时采集播报）。
- **核心技术选型（JTAG + 轻量硬件解码路线）**：
  - **传输通道**：利用 Spartan-6 原生 **`BSCAN_SPARTAN6`** 原语通过现有 JTAG 通道高速推流，无需额外采集卡
  - **轻量硬件解码**：在剩余 LUT/BRAM 预算内实现面向 JTAG 带宽优化的轻量帧内/帧间解压（如 4×4/8×8 块差分 + RLE / 轻量色彩量化 / ADPCM 音频），写入 SDRAM 乒乓双缓冲
  - **上位机推流端（`sw/`）**：Python 实时采集/转码、压缩封包并通过 JTAG 持续喂流，具备帧率统计与欠载保护
- **验收标准**：
  - PC 实时推流经 JTAG → FPGA 硬件解码 → SDRAM → PAL-D/K 单引脚 RF 输出闭环畅通，画面连续且音画同步

---

## Phase 2: Digital Terrestrial Multimedia Broadcast — DTMB (GB 20600-2006)

### M5 — PC 端离线 DTMB 调制与高阶带通 Δ-Σ 1-bit 码流生成
- **目标**：在 `sw/` 构建完整的国标 **DTMB (GB 20600-2006)** 离线发射软件链与射频 1-bit 量化验证器。
- **核心技术选型**：
  - **MPEG-TS 封装**：生成合规单节目 MPEG-TS 流（PAT/PMT/SDT/PCR + 测试视音频 ES）
  - **DTMB 物理层**：扰码、LDPC/BCH 编码、4-QAM / 4-QAM-NR 星座映射、PN420/PN945 帧头、$7.56\text{ Msym/s}$ 根升余弦成形
  - **高阶带通 Δ-Σ 调制**：4~6 阶带通 Δ-Σ 将复基带上变频信号量化为高速 1-bit 流，目标 8 MHz 频道带内 SNR > 25 dB
- **验收标准**：
  - Python 离线工具生成合规 1-bit 射频比特流，仿真频谱与解调星座图/MER 满足 DTMB 稳定接收门限

---

### M6 — 32 MB SDRAM 环形回放 + 单引脚 DTMB 射频发射
- **目标**：将离线生成的 1-bit DTMB 射频比特流预装至 AX309 的 **32 MB SDRAM**（经 MicroSD 或 JTAG 加载），由 FPGA 突发读取并经 BRAM FIFO 喂入 `OSERDES2` 单引脚无停顿环形发射。
- **核心技术选型**：
  - **频段规划**：VHF-H **171 MHz**（DS-6 频道，第一奈奎斯特区直出）或 UHF **474 MHz**（DS-13 频道，高阶奈奎斯特镜像 + 外部滤波衰减网络）
  - **流控架构**：SDRAM 全页突发读 → BRAM FIFO → `OSERDES2`（零欠载监控指示）
- **验收标准**：
  - 硬件流控实现零欠载持续环形发射；有线衰减接入支持国标 DTMB 的数字电视机或接收棒，成功搜台锁定并解码画面
