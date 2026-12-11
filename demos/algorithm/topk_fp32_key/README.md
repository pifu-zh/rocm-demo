# topk_fp32_key — aiter fp32↔uint32 排序键映射逐字剥离

**类目**: algorithm · **验证级别**: SOURCE_VERIFIED + HARDWARE_PASS（host-only）
**上游**: `aiter/csrc/include/topk_fp32_key.h` @ `1eab5ae12`（MIT），`cmp` 字节相同
**结果**: 见 `results/RESULTS.md`

## 模块内容（120 行，仅依赖 cstdint + hip_runtime）

radix 与 sampled 两个 top-k selector 共用的 fp32 排序键：
`fp32_to_sortable_bits`（DeepSelect distort 技巧：-0 在 +0 下、NaN 按符号带）、
`sortable_key_bits<NAN_HIGH>`（NAN_HIGH 平移段把 NaN 抬到 +inf 上）、
`radix_key_bits` / `radix_key_to_fp32_bits`（radix 反向序 + 逆映射）、
`NAN_HIGH_SHIFT`。模块尾部 `static_assert(keys_agree())` 编译期自证两个
selector 同序。

## Driver 验证

- 2562 格点（全指数 × 尾数集 × 双符号 + NaN payload）按文档全序排序后：
  邻对单调、往返、`radix_key_bits<false> == ~sortable` 运行时复验
- **跨版本对拍**：与 M6 radix_topk_select 改写版的独立 twiddle 全格点一致
- NAN_HIGH 双 selector 形态 + 翻转期望负对照

## Build & Run

```bash
cd demos/algorithm/topk_fp32_key && bash scripts/build_run.sh
```

## License

头文件上游 MIT 原文逐字保留。driver/脚本：Apache-2.0。
