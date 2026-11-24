# wrap_safe_serial — RDMA 序号回绕安全的比较与重建（C-07）

**类目**: runtime ｜ **验证等级**: `HARDWARE_PASS`（gfx1030 实测，T1-T4 全过，
`results/run_gfx1030.log`）
**上游对应**: `include/mori/core/transport/rdma/device_primitives.hpp:33-50`
AtomicMaxSerial @ `c5bdc391`（issue #626）+ `cco_scale_out.hpp:329-533`（24-bit
MSN 前向 delta 重建）

## 1. 原理说明

RDMA 的 postIdx/dbTouchIdx/doneIdx 是**自由跑动的 uint32 序号**，在 2^32 回绕——
"只有序数有意义，幅值无意义"（issue #626）。两个配套纪律：

1. **wrap-safe 比较**：`__hip_atomic_fetch_max` 按裸字比较，回绕点会保留大的
   pre-wrap 值使计数器**永久冻结**。mori 的解法是 int32 差值 CAS 循环：
   `while (int32_t(value - old) > 0) CAS(...)` —— int32 差值把 2^32 空间折叠成
   有符号比较域，回绕点两侧仍保持正确序关系（±2^31 内）。
2. **窄位序号重建**：硬件只给 24-bit MSN（BNXT/MLX5 collapsed-CQ），按前向
   delta `(msn - prev) & 0xFFFFFF` 折算重建全序——delta < 2^23 判为前向。

**实测矩阵**：

| 测试 | 内容 | 结果 |
|---|---|---|
| T1 | 裸字 fetch_max 跨回绕对照基线 | **计数器卡死 0xFFFFFFFF**（bug 形态实证） |
| T2 | AtomicMaxSerial 4 个起始点（含 0x80000000 半域 + 贴回绕点）× 64 线程 × 1024 步 | 全部恰前进 1024 步（跨回绕序数差精确） |
| T3 | 24-bit MSN 前向 delta 重建跨 2^24 | 6 词全前向 |
| T4 | stress 64 线程 × 2048 步（起始贴回绕点） | 恰前进 2048 步 |

T2/T4 的"期望"是序号 MAX 语义（64 线程推同一目标序列 → 计数器恰前进 iters 步）
——首版误按累加器写期望（64×iters），修正过程留档。

## 2. 上游出处

- `include/mori/core/transport/rdma/device_primitives.hpp:33-50`（AtomicMaxSerial
  全文 + issue #626 注释）
- `include/mori/cco/cco_scale_out.hpp:329-533`（24-bit MSN 前向 delta 重建）
- `include/mori/core/transport/rdma/providers/bnxt/bnxt_device_primitives.hpp:105-141`
  （MSN/PSN 打包单原子）
- 考古报告：`docs/archaeology/01-framework-core.md` §3.2、TECHNIQUE_CATALOG C-07

## 3. 独立实现说明

单文件 HIP C++。AtomicMaxSerial 为上游逐字复现（agent scope atomic）；T2/T4 从
4 个起始点（贴回绕/半域/零）推 1024/2048 步验证序数差；T3 用 24-bit 截断序列
跨 2^24 边界。

## 4. Reference / Correctness Test

判据 = 序数差（`final - start` 回绕安全减法）恰等于推进步数。T1 的"冻结"判定 =
计数器停在 0xFFFFFFFF。

## 5. 构建

```bash
demos/runtime/wrap_safe_serial/scripts/build_run.sh   # 容器内
```

## 6. Inspection

`results/run_gfx1030.log`（全 trace：冻结基线 + 4 起始点 + 24-bit 重建 + stress）。

## 7. Hardware Matrix

gfx1030 实测。序号回绕纪律是 IB/RDMA 协议的普遍要求（PSN 24-bit 回绕来自 IB
规范），跨架构通用。

## 8. Execution Result

ALL PASS（2026-11-24）。未验证事项：多 block/多 CU 并发推同一序号的硬件级竞争
密度（T2/T4 是单 GPU 2 block 级别）、真实 IB 网卡的 PSN 行为对照。
