# dpp_scan — aiter dpp_scan.h 逐字剥离（DPP inclusive 加法扫描）

**类目**: hardware · **验证级别**: SOURCE_VERIFIED + HARDWARE_PASS（默认 16-lane 面）
**上游**: `aiter/csrc/include/dpp_scan.h` @ `1eab5ae12`（MIT），`cmp` 字节相同
**依赖**: `opus/opus.hpp` + `opus/dtypes.hpp`（同批逐字入库，与 `warp_sort` 共源）
**结果**: 见 `results/RESULTS.md`（含三层移植性判定）

## 模块内容（52 行）

`dpp_add<ctrl,row_mask,bank_mask>`（x + DPP 搬移 x，old=0）、
`row_inclusive_sum_dpp<Lanes∈{2,4,8,16}>`（16-lane DPP 行内 inclusive 加法扫描，
row_shr:1/2/4/8 阶梯 + bank_mask 分组边界）、`wave_inclusive_sum_dpp`（跨行
row_bcast:15/31，**GFX9 专属**）。上游消费：topk_per_row / topk_sampled 的
0/1-flags 计数扫描。

## 移植性判定（本剥离核心产出）

- 默认 16-lane 扫描：gfx1030 位级干净（上游 5 处调用全部此形态）
- `<8>` 显式实例化：gfx1030 上**静默错值**（RDNA2 DPP bank_mask 语义与 GCN 不同）
- wave 全宽：**编译期阻断**（row_bcast 为 GFX10+ 非法 dpp_ctrl）

## Build & Run

```bash
cd demos/hardware/dpp_scan && bash scripts/build_run.sh
```

## License

三文件上游 MIT 原文逐字保留。driver/脚本：Apache-2.0。
