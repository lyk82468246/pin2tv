# pin2tv Roadmap (M0 – M6)

本路线图将 `pin2tv` 划分为 **第一阶段：模拟 PAL-D/K（M0–M4）** 与 **第二阶段：国标数字电视 DTMB（M5–M6）**，每个里程碑均坚持 **验证优先（Verification-First）**、严格 **Verilog-2001 + Spartan-6 原语** 与 **有线衰减射频安全测试** 原则。

---

## Phase 1: Analog PAL-D/K Single-Pin RF Transmitter

### M0 — 硬件握手与无头工具链闭环 (`blinky`)
- **目标**：打通 Windows 11 下 Xilinx ISE 14.7 全命令行无头构建链、自检仿真流程与 AX309 硬件下载验证。
- **核心交付**：
  - 工程规范 `AGENTS.md`、文档 `README.md` / `ROADMAP.md`、清洁 `.gitignore`
  - `scripts/build.ps1`（`xst` → `ngdbuild` → `map` → `par` → `trce` → `bitgen` + 资源/时序摘要解析）
  - `scripts/sim.ps1`（`iverilog`+`vvp` 严格 Verilog-2001 仿真与缺失检测）与 `scripts/flash.ps1`（`openFPGALoader`）
  - `rtl/common/blinky_top.v`、`constraints/ax309_blinky.ucf`、`sim/tb_blinky.v`
- **验收标准**：
  - `tb_blinky` 自检仿真输出 `PASS`
  - `scripts/build.ps1 -Target blinky` 零错误生成 `build/blinky/blinky.bit`，且 `Timing Score = 0`
  - 烧录到 AX309 后 4 颗 LED 肉眼可见流水闪烁，按下复位键 `L3` 立即复位重启

---

### M1 — 单引脚 49.75 MHz 黑白 PAL-D 测试图（DS-1 频道）
- **目标**：不接外部 DAC，仅靠单根 GPIO（经 33 Ω + 隔直电容 + 30~40 dB 衰减器 + 75 Ω 屏蔽同轴线）让普通模拟电视机在 **VHF-L DS-1（49.75 MHz 图像载波）** 频道上稳定锁定并清晰显示黑白测试图（彩条灰度、网格/棋盘、台标文字）。
- **核心技术选型**：
  - **时钟树**：`50 MHz` → `DCM_CLKGEN`（精准小数频率合成，逼近 $4 \times 49.75 = 199.00\text{ MHz}$ 或更高倍过采样载波时钟）→ `PLL_ADV` + `BUFPLL` → `OSERDES2`（最高 8:1 SDR 或 DDR 高速 1-bit 串行发射）
  - **视频时序**：严格 PAL 625 行 / 50 Hz 隔行扫描（$f_H = 15.625\text{ kHz}$，64 µs/行，含均衡脉冲、宽槽脉冲与消隐）
  - **射频调制**：负调制 AM（同步顶 100% 载波幅度、消隐 75%、纯白 12.5%），一阶/高阶 1-bit 脉宽/Δ-Σ 调制驱动 `OSERDES2`
  - **引脚**：使用前从 `docs/AX309_UG.pdf` 最终核实 `J2 Pin 3 (K16)` 与相邻 `J2 Pin 1 (GND)`
- **验收标准**：
  - 仿真验证行/场同步周期精度、消隐与同步顶电平比例、频谱主瓣位于 49.75 MHz
  - `Timing Score = 0`，资源占用远低于 LX9 上限
  - 实测有线接入电视机自动搜台/手动调谐 49.75 MHz，画面稳定无滚屏、无严重撕裂

---

### M2 — 1-bit 带通 Δ-Σ 彩色 PAL-D/K + 6.5 MHz 伴音
- **目标**：升级为完整彩色 PAL-D/K 信号（含色同步 Burst、逐行倒相 V 分量 4.43361875 MHz 彩色副载波）并叠加 **6.5 MHz FM 调频伴音**（单音/和弦/测试音频），依然仅从**单根 GPIO 引脚**发射。
- **核心技术选型**：
  - **PAL 彩色编码**：YUV → 精密相位累加 NCO 生成 $f_{sc} = 4.43361875\text{ MHz}$ 正交载波 + 逐行 $\pm 90^\circ$ V 倒相 + 10 周期色同步脉冲（Burst）
  - **伴音子载波**：$f_a = f_v + 6.5\text{ MHz} = 56.25\text{ MHz}$ FM 调频副载波（最大频偏 ±50 kHz，幅度比图像载波低 10~13 dB）
  - **1-bit 射频合成**：高速带通 Δ-Σ（Bandpass Delta-Sigma）调制器 + `OSERDES2`（典型位率 400–800 Mbps），将量化噪声推离 48.5–57.0 MHz 频道通带
  - **上位机辅助**：Python 频谱仿真脚本验证带内 SNR、邻道杂散与残留边带/双边带特性
- **验收标准**：
  - Python + RTL 联合仿真验证频谱在 49.75 MHz（图像）、54.18 MHz（色度边带）、56.25 MHz（伴音）特征准确
  - `Timing Score = 0`，DSP48A1 与 BRAM 利用率健康
  - 电视机稳定锁色（彩条色相正确，无明显串色/彩虹纹）且扬声器清晰播放伴音

---

### M3 — 板载 32 MB SDRAM 帧缓存 + SPI MicroSD 短片播放
- **目标**：脱离静态测试图，引入板载 `W9825G6KH` 32 MB SDRAM 双缓冲帧存与 SPI MicroSD 读取控制器，实现自定义静态高清图（如经典 PM5544 测试卡、照片）及离线转码短片（如 Bad Apple!! / 动画片段）循环播放。
- **核心技术选型**：
  - **引脚核实**：逐一对照 `docs/AX309_UG.pdf` 核对 SDRAM 与 MicroSD 全部引脚及电平标准
  - **SDRAM 控制器**：轻量级自研 Verilog-2001 SDRAM 突发控制器（支持双帧缓冲防撕裂 + 行缓冲异步 FIFO 跨时钟域至像素时钟）
  - **存储格式**：低复杂度 YUV422 / YUV420 或调色板帧流 + PCM 音频块，上位机 `sw/` 提供 FFmpeg → 原始镜像转换脚本
- **验收标准**：
  - SDRAM 读写压力自检通过，无花屏/丢行
  - 从 MicroSD 连续读取并流畅播放 ≥ 25 fps（隔行 50 场/秒）带伴音短片

---

### M4 — JTAG + 轻量硬件编解码实时动态音视频推流
- **目标**：实现 PC 端实时画面/摄像头/桌面/视频经 JTAG 实时推送到 AX309，并在电视机上低延迟实时播放动态彩色有声电视节目。
- **核心技术选型（JTAG + 轻量硬件解码路线）**：
  - **传输通道**：利用 Spartan-6 原生 **`BSCAN_SPARTAN6`** 原语通过现有下载器 JTAG 通道高速传输压缩帧流，无需额外串口/USB 扩展板（兼容 `openFPGALoader` / FTDI/Xilinx JTAG 吞吐）
  - **轻量硬件解码**：在剩余 LUT/BRAM 预算内实现面向 JTAG 带宽优化的轻量帧内/帧间解压（如 4×4/8×8 块差分 + 行程编码 RLE / 轻量色彩量化 / ADPCM 音频），写入 SDRAM 双缓冲
  - **上位机推流端（`sw/`）**：Python 实时采集/转码、压缩封包并通过 JTAG 持续喂流，具备帧率统计与欠载保护
- **验收标准**：
  - PC 实时推流经 JTAG → FPGA 硬件解码 → SDRAM → PAL-D/K 单引脚 RF 输出闭环畅通
  - 电视端画面连续流畅、音画同步、无长时间卡顿或掉锁

---

## Phase 2: Digital Terrestrial Multimedia Broadcast — DTMB (GB 20600-2006)

### M5 — PC 端离线 DTMB 调制与高阶带通 Δ-Σ 1-bit 码流生成
- **目标**：在 `sw/` 构建完整的国标 **DTMB (GB 20600-2006)** 离线发射软件链与射频 1-bit 量化验证器。
- **核心技术选型**：
  - **MPEG-TS 封装**：生成合规单节目 MPEG-TS 流（含 PAT/PMT/SDT/PCR 及测试视频/音频 ES）
  - **DTMB 物理层**：实现扰码、LDPC/BCH 编码、星座映射（优先选抗噪裕度最高的 **4-QAM / 4-QAM-NR** 或 16-QAM，帧头 **PN420 / PN945**，单载波或 3780 子载波 TDS-OFDM）、根升余弦成形滤波（$7.56\text{ Msym/s}$，占用带宽 ~7.56 MHz / 8 MHz 频道）
  - **高阶带通 Δ-Σ 调制**：将复基带 I/Q 上变频并经高阶（4~6 阶）带通 Δ-Σ 调制器转为高速 1-bit 比特流，使 8 MHz 信号带内 MER/EVM 远高于 DTMB 解调门限（4-QAM 理论门限约 5–8 dB，目标带内 SNR > 25 dB）
  - **软件验证**：离线计算功率谱密度、带内 MER，并尽量用开源 SDR/DTMB 解调器自测解码
- **验收标准**：
  - Python 离线工具生成合规的 1-bit 射频比特流文件
  - 仿真频谱与解调星座图/MER 满足 DTMB 4-QAM 稳定接收门限

---

### M6 — 32 MB SDRAM 环形回放 + 单引脚 DTMB 射频发射
- **目标**：将离线生成的数秒（含无缝循环 TS 或重复测试帧）1-bit DTMB 射频比特流预装至 AX309 的 **32 MB SDRAM**（经 MicroSD 或 JTAG 加载），由 FPGA 以恒定高速率连续突发读取并送入 `OSERDES2` 单引脚发射。
- **核心技术选型**：
  - **频段规划**：
    - **方案 A（VHF-H）**：中心频率 **171 MHz**（中国数字电视 DS-6 频道，167–175 MHz），基带直出（例如 `OSERDES2` 采样率 ~684–800 Mbps，直接落入第一奈奎斯特区）
    - **方案 B（UHF 奈奎斯特镜像）**：利用高速 1-bit 序列的高阶奈奎斯特镜像（如 2nd/3rd Nyquist zone）落在 **UHF 474 MHz**（DS-13 频道）等标准数字电视频点，结合外部带通/高通衰减网络抑制基波与低频镜像
  - **带宽核算**：`W9825G6KH` 16-bit SDRAM 在 133–166 MHz 下理论峰值吞吐约 2.1–2.6 Gbps；受刷新与行切换开销约束，支持 600–950 Mbps 持续 1-bit 流回放（32 MB ≈ 268 Mbits，在 684 Mbps 下可循环约 0.39 秒的无缝静态 I 帧/超短 TS 片段）
  - **流控架构**：SDRAM 全页突发读 → 大容量 BRAM FIFO 缓冲 → `OSERDES2`（8:1）无停顿发射（欠载检测指示灯）
- **验收标准**：
  - 硬件流控实现零欠载（FIFO underflow 计数为 0）持续环形发射
  - 经隔直 + 衰减 + 75 Ω 屏蔽同轴线接入支持国标 DTMB 的数字电视机或 DTMB USB 电视棒，成功搜台、锁定频道并解码出画面！
