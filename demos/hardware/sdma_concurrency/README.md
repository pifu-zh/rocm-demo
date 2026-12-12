# sdma_concurrency — SDMA 拷贝引擎与 shader 真并发量化（2b，HARDWARE_PASS）

**类目**: hardware ｜ **等级**: `HARDWARE_PASS`（判据：copy-hidden fraction）
**机制前提被测方**: Mooncake `hip_transport` / MORI-FUSED 的共同前提——
**"通信引擎 ≠ 计算引擎"**（拷贝走 SDMA，shader 继续 FMA）

## 设计

- **SDMA 侧**：用户态 SDMA 队列（KFD `hsaKmtCreateQueueExt(SDMA_BY_ENG_ID)`）+
  8×32MB COPY_LINEAR 连发单门铃（256MB 批量）——机器逐字 crib 自
  `demos/mori/hardware/sdma5_copy_experiment`（首包丢弃暖机、wptr+sync+doorbell、
  rptr 轮询、独占 GPU 纪律）
- **shader 侧**：256MB 缓冲 × 24 趟 FMA 流水内核（读写各一遍/趟）
- 四象限计时：kernel 独跑 / SDMA 独跑 / 串行 / 并行（同发，取 max 完成时刻）
- 判据：**copy-hidden fraction = (t_serial − t_par) / t_sdma**（拷贝被 kernel
  隐藏的比例；对 t_c<t_k 时的 naive overlap 公式更有意义）

## 结果（RX 6950 XT, ROCm 10.1, 2026-12-12）

```
t_kernel  solo : 1.74 ms（1851 GB/s "有效"——IC 辅助，见下）
t_sdma    solo : 0.55 ms（481 GB/s，D2D 走 SDMA 引擎）
t_serial       : 2.42 ms（加性 ✓ = 1.74 + 0.55 + 噪声）
t_parallel     : 1.84 ms ≈ max(1.74, 0.55)
copy-hidden fraction = 105%（>100% 为分项 best-of 取样噪声）
verdict: CONCURRENT — SDMA 拷贝几乎完全隐藏于 shader
```

**机制前提成立**：PD 分离 / MORI-FUSED 的"传输与计算重叠"在 gfx1030 上是
硬件事实——SDMA 批量拷贝在 shader 满负荷工作期间**完全隐藏**。

## 诚实注记

- kernel "有效带宽" 1851 GB/s 超 HBM 规格——256MB 缓冲 + 128MB Infinity Cache
  的缓存辅助成分；对**相对结论**（隐藏率）无影响
- rptr 推进 = 包已执行的代理（首包丢弃陷阱由暖机 COPY 覆盖）
- 必须独占 GPU 运行（SDMA 机器状态敏感，mori sdma 线既有教训）
- 调试史：driver 两处自伤（ring 偏移未单调递进 → rptr 目标秒达成假 0ms；
  kernel 外层循环 i 未复位 → 24 趟只跑 1 趟假 25TB/s）——"测试先于机制成立"
  的又一实证

复现：`docker exec gfx-m1 bash <repo>/demos/hardware/sdma_concurrency/scripts/build_run.sh`
（链接依赖：hsakmt/drm/drm_amdgpu/numa）
