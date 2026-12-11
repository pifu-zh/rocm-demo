# mx_scale_round — aiter MX E8M0 块缩放舍入模块逐字剥离

**类目**: emulation · **验证级别**: SOURCE_VERIFIED + HARDWARE_PASS
**上游**: `aiter/csrc/include/{mx_quant_utils.h, quant_amax_floor.h}`
@ `1eab5ae12`（MIT），两文件 `cmp` 字节相同
**结果**: 见 `results/RESULTS.md`

## 模块内容（246 + 20 行，唯一依赖 <cstdint>）

E8M0 块缩放四种舍入模式（RoundDown/RoundUp/Even/Ceil ↔ torchao FLOOR/RCEIL/
EVEN，Quark 命名）× 三个 dtype 常量特化（FP4_E2M1 / FP8_E4M3 / FP8_E4M3_FNUZ）；
`fp_f32_to_e8m0_scale` / `fp_f32_to_e8m0_block_scale`（byte+f32 双产出）、
`E8m0BlockScale::inv_scale()`（rcp 路径，256 字节边界行为有源码级声明）、
`mx_scale_shuffle_idx`（tiled MX 布局 swizzle 索引）、`kAmaxFloor`（全零组
量化地板，ATOM AMAX_FLOOR 同源）。

## Driver 验证

- 4096 amax × 4 模式 × 3 dtype = 49152 案例扫掠，位级 vs 宿主双精度模型
- inv_scale 全 256 字节 vs 1.0f/dq（文档声明：仅 byte 254 例外）
- shuffle 索引 tile 满映射双射性
- 负对照性质：RoundUp vs RoundDown 在非 2 幂 amax 上输出必然不同（扫掠隐含）

## Build & Run

```bash
cd demos/emulation/mx_scale_round && bash scripts/build_run.sh
```

## License

两文件上游 MIT 原文逐字保留。driver/脚本：Apache-2.0。
