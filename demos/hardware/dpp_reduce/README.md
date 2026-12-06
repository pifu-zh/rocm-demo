# dpp_reduce — aiter hip_reduce.h 逐字剥离（DPP 波内归约树）

**类目**: hardware · **验证级别**: SOURCE_VERIFIED + HARDWARE_PASS
**上游**: `aiter/csrc/include/hip_reduce.h` @ `1eab5ae12`（MIT），`cmp` 字节相同
**依赖 stub**: `include/aiter_hip_common.h`（excerpt：仅 WarpSizeValue/WARP_SIZE，
上游 623-650 行原文；真文件 732 行另列路线图）
**结果**: 见 `results/RESULTS.md`

## 模块内容

`wave_reduce`（DPP 树：quad_perm→quad_perm→row_xmask:7→row_xmask:15→
permlanex16，GFX9/RDNA2 双分支）、`multithread_reduce`（thread_num 2/4/8/16/32
的 DPP 阶梯——moe_fused_gate 的行内归约就用它）、`wave_reduce_ds` /
`cross_wave_reduce` / `thread_broadcast` / `shuffle` / `KeyValuePair` +
Sum/Max/Min/ArgMax/ArgMin（平局低 key 规则 = core/topk_softmax 钉死的同一条）。

## Driver 验证（严格上游调用面）

- 全波 `wave_reduce<float, Sum/Max, WARP_SIZE>` —— topk_softmax_kernels_group.cu 同款
- `multithread_reduce` 4 线程/行 ArgMin/ArgMax/Min/Max —— moe_fused_gate 同款
- ArgMax 平局方向 + 翻转期望负对照
- 期望全部来自宿主整数模型（位级安全），无共享代码路径

## Build & Run

```bash
cd demos/hardware/dpp_reduce && bash scripts/build_run.sh
```

## License

`include/hip_reduce.h`：上游 MIT 原文逐字保留。driver/脚本：Apache-2.0。
