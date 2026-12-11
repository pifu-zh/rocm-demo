# aiter_dispatch — aiter AT_DISPATCH 宏族逐字剥离

**类目**: algorithm · **验证级别**: SOURCE_VERIFIED + HARDWARE_PASS（host-only）
**上游**: `aiter/csrc/include/{aiter_dispatch.h, aiter_enum.h}` @ `1eab5ae12`（MIT），`cmp` 字节相同
**依赖 stub**: `aiter_hip_common.h` excerpt（AITER_CHECK/check_fail/AiterThrowGuard）
**结果**: 见 `results/RESULTS.md`

## 模块内容

PyTorch AT_DISPATCH 风格的 dtype/vec-size 分发宏族：
`AT_DISPATCH_SWITCH_rmTorch` + `AITER_DISPATCH_FLOATING16_TYPES_rmTorch` +
`VLLM_DISPATCH_FLOATING_TYPES_rmTorch` + `AITER_DISPATCH_CASE_VEC_SIZE_rmTorch`
（32..1 阶梯）+ `cpp_type_from_aiter_dtype` 映射（fp8/fp16/bf16/fp32/i4x2/
fp4x2/u8/i8/i16/i32/u32/i64/u64 → cpp 类型）。上游消费：rmsnorm_quant、
quant_mxfp4/6_gemm、fused_qk_norm 等 kernel。

## Driver 验证

- 三条 ladder 的类型绑定（__half/hip_bfloat16/float）
- VEC_SIZE 全档 constexpr 绑定
- 错误路径：AiterThrowGuard 下抛 runtime_error，消息含 NAME + dtype 串

## Build & Run

```bash
cd demos/algorithm/aiter_dispatch && bash scripts/build_run.sh
```

## License

两文件上游 MIT 原文逐字保留。stub/driver/脚本：Apache-2.0。
