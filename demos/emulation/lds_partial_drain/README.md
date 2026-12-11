# lds_partial_drain — 软 TMA 直通路径的部分排空值曲线（HARDWARE_PASS + PERFORMANCE_MEASURED）

**类目**: emulation ｜ **等级**: `HARDWARE_PASS + PERFORMANCE_MEASURED`（全部变体位级互检 + ISA 取证）

aiter 软 TMA 的核心主张：`buffer_load→LDS` 零 VGPR 直通 + `s_waitcnt vmcnt(N)` 部分排空
软件流水线。本实验把这条主张放到它的**原生政权**（低占用、1 wave32/wg、重消费端）下
量化，用带校验的重做版替换了 11-24 作废的原型（旧版：寄存器往返路径、无正确性校验、
vmcnt(32) 按每波粒度是 no-op）。

## 设计

- 1 wave32/workgroup（`-mno-wavefrontsize64`），每 tile 每波**恰好 1 条 VM 指令**
  （32 lane × dword，128B）→ 部分排空 = `vmcnt(1)`，每波粒度下语义精确
- 双缓冲 LDS 直通：prologue 后每轮 `issue(t+1) → wait → consume(t)`；
  末 tile 单独 `vmcnt(0)`（v1 的教训：末 tile 无人等 → iters≤4 全损坏）
- 消费端 = 每 lane 一条 FMA 链（iters 可调），带宽保持率曲线就是实验本身
- 四变体：serial（阻塞基线）/ dblbuf_fd（vmcnt(0)，预取死掉消融）/
  dblbuf_pd（vmcnt(1)，aiter fence-N 形）/ dblbuf_nw（无等待，负对照）
- **正确性契约**：全变体输出位级互检（同算术序列），每轮 3 reps 全查

## 结果（RX 6950 XT, ROCm 10.1, 2026-12-12）

PD（部分排空）对 serial 的增益（全部位级一致，`results/run_gfx1030.log`）：

| 消费端 iters（flop/B） | LOW 40 波（1 波/CU） | HIGH 1280 波 | HIGH-IC 640 波×256 tile |
|---|---|---|---|
| 1 (~0.5) | **+71.8%** | +69.4% | +53.1% |
| 4 (~2) | +64.6% | +57.3% | +44.6% |
| 17 (~8.5) | +43.2% | -23.2% | +16.0% |
| 68 (~34) | -2.1% | -51.8% | -23.8% |
| 272 (~136) | -16.4% | -54.3% | -36.7% |

- **轻消费端部分排空赢 50-70%**，交叉点落在 ~10-30 flop/B——与既有的
  "~17 flop/B 平衡点" 吻合；aiter 真实用形（attention K tile GEMM 消费）
  就在赢的那一侧
- **重消费端反输 17-36%**（三条假说均证伪：InfinityCache 溢出（20MB 全装下
  照样反输）、双缓冲 bank 同相（bank 移相 pad 零效果——软件版 TDM
  pad_interval/pad_amount 手法）、循环展开伪影（unroll 1 只移交叉点不翻极性））。
  机制未定，存疑假设：MUBUF-LDS 写流与 DS 读流的 LSU 级干扰
- 绝对带宽数字带缓存喂食成分（HIGH 配置工作集大部分落在 InfinityCache）——
  结论看**相对结构**不看绝对值

## 直通路径硬指标（todo 四指标，`results/isa/`）

| 指标 | 实测 |
|---|---|
| 传输路径 VGPR | **0**（全变体 kernel 总 VGPR = v0-v4 共 5 个，缓冲深度不涨寄存器）|
| 每 16B 指令数 | 1 条 `buffer_load_dword...lds` / 128B 波-tile = **0.125 条/16B**（+1 条 ds_read/128B 消费侧）|
| 带宽 | LOW 轻消费端 26.5→45.3 GB/s（+71%）；HIGH-IC 340→524 GB/s |
| 重计算带宽保持率 | iters=272 时保持 31.9 GB/s（serial 2.0-52.7 区间的一致衰减）|

## 负对照的两层真相

1. **源级 NW 不构成机器级竞态**：LLVM waitcnt pass 在 NW 变体插入了 vmcnt(0)
   （ISA 实证），10/10 reps 位级一致——源级删等待在本形状下被编译器自防
   （与 11-24 审计 M4a "编译器自发 vmcnt(4)" 同一现象的正向确认）
2. **机器级缺等待证据 = v1 的末 tile bug**：vmcnt(1) 在末轮只剩 1 条 outstanding
   时直接放行 → iters≤4 全部损坏（消费快于 HBM 延迟时真读飞行中数据）。
   这就是等待承重的原生演示，修复后（末 tile vmcnt(0)）全部位级干净

## 复现

`docker exec gfx-m1 bash <repo>/demos/emulation/lds_partial_drain/scripts/build_run.sh`
（set -euo pipefail；构建+运行+unbundle+逐内核等待结构分析到 `results/isa/wait_structure.txt`）
