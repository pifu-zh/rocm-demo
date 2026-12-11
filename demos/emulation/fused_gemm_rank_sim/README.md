# fused_gemm_rank_sim — MORI-FUSED 概念的单卡 rank 仿真（HARDWARE_PASS）

**类目**: emulation ｜ **等级**: `HARDWARE_PASS`（位级全对 + 错路负对照命中 + 实测融合增益）

mori MORI-FUSED 的核心概念——**GEMM 与集合通信融合进一次 kernel 启动**（算完的 tile
立刻"发给"其他 rank）——在单卡上仿真：远端 rank = 独立设备缓冲（无真实互连）。
上游为它自建 FlyDSL（见 `demos/mori/compiler/flydsl_kernel_model`）；本 demo 只取
**调度结构**，HIP C++ 复现。

## 设计

- 形状刻意选在**通信不可忽略**的政权：M=N=4096, K=64（瘦 GEMM、写边界——MoE
  dispatch 的形状家族），C=67MB，epilogue scatter 到 3 个"远端 rank"=201MB
- UNFUSED = [gemm kernel] 同步 [scatter kernel]（二次过 C）；FUSED = 单 kernel，
  epilogue 里本地 + 3 远端一起写，store 流与其余 block 的 FMA 重叠（TLP）
- 正确性：fused C vs unfused C 位级一致（同算术序列）；每个 rank 缓冲 vs C 位级一致
- **错路负对照**（checker 非空洞证明）：rank2 目的基址偏移一行 → checker 必须命中

## 结果（RX 6950 XT, ROCm 10.1, 2026-12-12）

```
gemm only            0.456 ms   (147 GB/s)
scatter only         0.722 ms   (372 GB/s)
UNFUSED gemm+scatter 1.126 ms   (238 GB/s)
FUSED (1 kernel)     0.607 ms   (442 GB/s)
fusion gain: 85.5%（复跑 89.6%）
```

- **融合增益 +85~90%**：融合甚至快于 scatter 单独一遍（0.607 < 0.722 ms）——
  GEMM 的全部计算+本地 C 写入完全隐藏在 scatter 的时间包络里，接近理想重叠
- 单卡"远端"= 同一块 HBM，这里测到的是**结构收益**（启动消除 + store/FMA 重叠）；
  真实互连更慢更延迟 → 融合侧的实际赢面只会更大（本实验是该收益的**下界**）

## 边界与诚实注记

- rank 缓冲逐字节 vs C 比对（位级）；fused 与 unfused 是不同 kernel 的同算术序列
  → 位级一致是硬契约
- 错路控制通过**基址偏移**注入（非 kernel 变体），模拟"写错 rank"这一真实事故类
- mori 上游的设备侧触发（`sdma.put` from kernel / CoopScope）是多卡机制，按
  12-12 裁剪不做；单卡版用核内 scatter 保留了"计算与通信同一 kernel"的结构

## 复现

`docker exec gfx-m1 bash <repo>/demos/emulation/fused_gemm_rank_sim/scripts/build_run.sh`
（set -euo pipefail；probe 汇总 fail 计数 sys.exit）
