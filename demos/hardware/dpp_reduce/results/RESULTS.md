# Results — dpp_reduce（aiter hip_reduce.h 逐字剥离）2026-12-06

环境：容器 gfx-m1（rocm-dev:10.1.0 = core-10.1，HIP 7.16 / AMD clang 24），
GPU RX 6950 XT（gfx1030，warpSize 32），-O3。

## 判定：SOURCE_VERIFIED + HARDWARE_PASS

| 检查 | 结果 |
|---|---|
| 逐字拷贝 | `cmp` 字节相同 vs aiter @ 1eab5ae12 `csrc/include/hip_reduce.h` |
| 全波 Sum/Max（上游 `WARP_SIZE` 调用形） | 位级 PASS（整数化浮点，和精确可表示） |
| multithread_reduce 8 行 × 4 线程（moe_fused_gate 原生形状，ArgMin/ArgMax/Min/Max） | 位级 PASS（8 行 key+value 全对） |
| ArgMax 无平局 | 全 lane 一致 key=22，PASS |
| ArgMax 平局（lane 5/20 同值） | key=5（低 key 胜）——与 core 改写版钉死的上游规则一致 |
| 负对照（翻转平局期望） | 与实测不同 → 平局方向被真实测量 |

## 剥离注记

- 依赖 `aiter_hip_common.h` 只为 `WarpSizeValue`/`WARP_SIZE` 一个符号——excerpt
  stub（上游 623-650 行原文），注明宿主路径不可运行时使用（上游同款警告）。
- DPP 树取非 GFX9 分支（quad_perm + row_xmask:7/15 + warp_permlanex16），
  gfx1030 原生指令面，与源码 arch-guard 一致。
- **上游调用面纪律**：全部调用点都用 `WARP_SIZE`(32) 全波宽（grep 实证）；
  driver 初版的 `WarpSize<32` 宽度梯子是发明出来的未定义语义，已按协议删除。
- 本验证同时补审计的"镜像误读盲区"课：期望全部来自宿主整数模型，与模块无
  共享代码路径。
