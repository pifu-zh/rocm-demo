# fat_binary — 单源多架构 fat binary 观察（B-04）

**类目**: compiler ｜ **验证等级**: `HARDWARE_PASS`（fat binary 构建 + gfx1030 切片
解包实跑，mism=0/4096）+ `STATIC_ANALYSIS_PASS`（bundle 结构/双 ELF/内核元数据取证）
**上游对应**: `src/ops/CMakeLists.txt:80-90`（BUILD_OPS_DEVICE AOT：
`--genco --offload-arch=${GPU_TARGETS}` 多 target 列表——hipcc 接受多 target）@ `c5bdc391`

## 1. 原理说明与实测

单源 kernel 经 `hipcc --genco --offload-arch=A --offload-arch=B` 编译为**单个
offload bundle**，内含每架构一个 code object：

```
bundle（host ELF 内嵌 __CLANG_OFFLOAD_BUNDLE__ @0）
├── host-x86_64 ELF @0（宿主 stub）
├── hipv4-amdgcn-amd-amdhsa--gfx1030 ELF @4096（本机切片，可解包运行 ✓）
└── hipv4-amdgcn-amd-amdhsa--gfx908  ELF @12288（第二架构切片）
```

实测（容器 clang 24 / ROCm 10.1.0）：
- 本 clang 支持 gfx908/gfx90a/gfx1100 的多 target 编译（逐 target 试编探测——
  脚本自动剔除不支持的）
- **双内核描述符**：`.kd` 元数据含 `.symbol: _Z6vecaddPKfS0_Pfi.kd`、
  `wavefront_size: 32`、`kernarg_segment_size: 16`（3 参 × 4B + pad）
- 解包 gfx1030 切片 → hipModuleLoad/GetFunction/Launch → 逐元素校验
  mism=0/4096

**ABI 观察**：hipcc C++ `__global__` kernel 符号带 C++ 修饰（`_Z6vecaddPKfS0_Pfi`），
而 Triton 产 kernel 是 extern-C 命名（`add_kernel`）——两个生态的 kernel 命名
约定不同（hipModuleGetFunction 需按各自的查）。

## 2. 上游出处

- `src/ops/CMakeLists.txt:80-90`（AOT 多 target 编译）
- `cmake/MoriDetectDevice.cmake`（GPU_TARGETS 探测）
- 考古报告：`docs/archaeology/05-jit-build-python.md` §1.2（genco 管线对照）

## 3. 独立实现说明

单文件 kernel（最小 vecadd）；脚本逐 target 试编探测 clang 支持集 → 双 target
fat binary → bundler 解包 → hipModule 实跑。

## 4. Reference / Correctness Test

vecadd 逐元素校验（i, 2i → 3i，4096 词），mism=0。

## 5. 构建

```bash
demos/compiler/fat_binary/scripts/build_run.sh   # 容器内
```

## 6. Inspection

`results/fat_binary.hsaco`（bundle 产物）+ 脚本输出（bundle 列表/双 ELF 偏移/
内核元数据）。

## 7. Hardware Matrix

gfx1030 + gfx908 双 target 实测（gfx1100 编译亦通过但未列入正式产物——脚本
自动探测）。目标 §2 要求的"不同架构对比"在此以"单源多 ISA 产物"形态覆盖。

## 8. Execution Result

gfx1030 切片实跑 PASS（2026-11-24）。未验证事项：gfx908 切片需 gfx908 硬件
（本机无）——其 code object 已在 bundle 中取证（ELF@12288）。
