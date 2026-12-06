# warp_sort — aiter warp_sort.h + opus 设备半 逐字剥离（波内 bitonic 排序/前缀和）

**类目**: hardware · **验证级别**: SOURCE_VERIFIED + HARDWARE_PASS
**上游**: `aiter/csrc/include/{warp_sort.h, opus/opus.hpp, opus/dtypes.hpp}`
@ `1eab5ae12`（MIT），三文件 `cmp` 字节相同
**依赖**: opus.hpp 为 warp_sort.h 唯一依赖，随依赖逐字入库（= 路线图
"opus 设备半"；host 半见 `demos/compiler/opus_dsl_host`）
**结果**: 见 `results/RESULTS.md`

## 模块内容

warp 级 bitonic 归并排序家族：`warp_bitonic_merge_sort_to_reg`（全波排序，
lane i 持 i-th 位）、`build` / `combine` / `build_with_early_stop` 拆分形态、
`warp_merge_sort_to_reg`（含 payload KV 形态）、`warp_arg_merge_sort_combine2`、
`warp_cumsum`（row_shr DPP 阶梯 inclusive 前缀和）。全部基于
`__builtin_amdgcn_mov_dpp`/`update_dpp`（RDNA2 原生）+ opus::number<> 立即数
编码纪律（s_waitcnt 同款：立即数必须编译期烘焙）。

## Driver 验证（严格上游调用面）

- `to_reg<float>(v, number<32>)` 降序全波排序 → 宿主排序模型位级对比
- `warp_cumsum` inclusive → 宿主前缀和位级对比
- 负对照：升序期望与降序输出必须全 lane 不同
- 上游 wave64 `build_with_early_stop` 阶梯（:1378-1439）暂未覆盖（README 注明）

## Build & Run

```bash
cd demos/hardware/warp_sort && bash scripts/build_run.sh
```

## License

三文件上游 MIT 原文逐字保留。driver/脚本：Apache-2.0。
