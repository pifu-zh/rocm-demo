# custom_all_reduce — aiter 多卡 all-reduce 模块逐字剥离（COMPILE_BLOCKED 判定）

**类目**: hardware · **验证级别**: SOURCE_VERIFIED + COMPILE_BLOCKED
**上游**: `aiter/csrc/include/custom_all_reduce.cuh`（6862 行）+ 全依赖闭包 10 头
文件 @ `1eab5ae12`（MIT），11 文件 `cmp` 字节相同
**结果**: 见 `results/RESULTS.md`

## 模块内容

多卡 all-reduce 全家：`Signal`/`RankData`/`RankSignals`/`AllGatherV` 类型族，
`cross_device_reduce_1stage_naive` / 2stage / `allgather_*` kernel 族，
IPC handle + 跨进程显存映射。依赖闭包全部逐字在库（aiter_common 四件 +
mx_scale_round 两件 + hip_float8 两件 + opus 两件——此前剥离的直接复利）。

## 为什么只有 COMPILE_BLOCKED

1. 运行时需 ≥2 GPU（IPC 语义），单卡环境不可验证——欠账注明
2. 编译即阻断：模块使用 `CU_POINTER_ATTRIBUTE_RANGE_START_ADDR`（:4826/:4843），
   ROCm 10.1 头文件不携带该常量（新版 HIP/CUDA 才有），aiter 全库亦无定义。
   `scripts/verify.sh` 可执行地记录这一阻断（期待特定错误并断言其出现）。
   不伪造常量数值——错误的 RANGE 校验会静默破坏指针安全检查。

## 复验

```bash
cd demos/hardware/custom_all_reduce && bash scripts/verify.sh   # EXIT 0 = 阻断如档
```

## License

11 文件上游 MIT 原文逐字保留。verify 脚本：Apache-2.0。
