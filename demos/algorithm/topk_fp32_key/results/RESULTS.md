# Results — topk_fp32_key（aiter topk_fp32_key.h 逐字剥离）2026-12-11

环境：容器 gfx-m1（rocm-dev:10.1.0）宿主侧（模块全 `__host__ constexpr`，
纯 CPU 验证），-O3。

## 判定：SOURCE_VERIFIED + HARDWARE_PASS（host-only 模块）

| 检查 | 结果 |
|---|---|
| 逐字拷贝 | `cmp` 字节相同 vs aiter @ 1eab5ae12 `csrc/include/topk_fp32_key.h` |
| 模块自带 `static_assert(keys_agree())` | 编译通过即通过（边界向量 + NaN 向量的 constexpr 全查） |
| 2562 格点（256 指数 × 5 尾数 × 2 符号 + NaN payload 集）按文档 IEEE 全序排序后 | 顺序/往返/邻对单调：**0 失败** |
| 跨版本对拍 | 逐字版 `radix_key_bits<false>` vs **M6 radix_topk_select 改写版的独立 twiddle**：全格点一致 |
| NAN_HIGH 模式 | 两种 selector（sortable/radix）均把 ±NaN 排到 +inf 上侧 |
| 负对照（radix 方向 vs sortable 方向期望） | 1.0f 处必然不同 → 键方向被真实测量 |

## 剥离注记

- 本模块自带编译期自证（static_assert）——剥离成本极低，但格点扫描 + 跨版本
  对拍补上了"运行时真值"和"与 lab 改写资产的一致性"两层。
- 交叉对拍对象 = `demos/algorithm/radix_topk_select` 的独立 twiddle（不同会话
  各自实现）——审计"镜像误读盲区"的正解：不同时期的两份实现必须全格点一致。
- 排序格点检查曾因格点未按全序排列而假 FAIL 一次（模型 bug，非模块）。
