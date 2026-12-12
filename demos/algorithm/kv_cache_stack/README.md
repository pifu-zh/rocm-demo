# kv_cache_stack — aiter KV-cache 主线逐字剥离（HARDWARE_PASS + 三层移植性判定）

**类目**: algorithm ｜ **等级**: `HARDWARE_PASS`（工作调用面位级全对）+ **COMPILE_OK 全文件**
**上游**: aiter @ `1eab5ae12`（MIT）——**主线搬迁**，全文件 cmp 逐字入库（`results/cmp_ledger.txt`）

## 入库清单（verbatim，全部 cmp 相同）

| 文件 | 行数 | 上游路径 |
|---|---|---|
| `src/cache_kernels.cu` | **5980** | `csrc/kernels/cache_kernels.cu`（KV-cache kernel 全家族 + host 封装）|
| `include/cache.h` | 171 | `csrc/include/`（API 头：reshape/concat/swap/copy/indexer/fused 全族）|
| `include/aiter_tensor.h` | 225 | torch-free POD+RAII 张量（`AiterTensor::empty/zeros`）——之前堵住 quant.h 的依赖链就此打通 |
| `include/aiter_opus_plus.h` | 965 | opus 扩展 |
| `include/aiter_stream.h` | 35 / `include/lru_cache.h` | 80 | 小件 |
| `include/attention_dtypes.h` + `attention_generic/dtype_{fp16,fp32,bf16,fp8}.cuh` | 7+66+505+252+458+68 | vLLM 系 dtype 家族（含 GCN asm 路径与 ROCm 回退）|
| 已有依赖的自含副本 | — | aiter_hip_common/aiter_enum/aiter_logger/ck_tile_shim/aiter_dispatch/quant_amax_floor/mx_quant_utils/hip_reduce/opus（与既有剥离 cmp 一致）|

## gfx1030 编译面

**全 5980 行 + 依赖闭包编译通过**（exit 0，4.9MB 对象）。关键构建旗 **`-DUSE_ROCM`**：
dtype 家族的 GCN asm（`mov.b32`/`cvt.f32.f16` 的 `h`/`=f` 约束）在 `#ifndef USE_ROCM`
分支里——不加旗直接 8 个 asm 约束错误。这是 vLLM 系上游的固有构建旗，非改造。

## Driver 结果（上游调用面 cache.h）

| 调用 | 形状 | 结果 |
|---|---|---|
| `aiter::reshape_and_cache`（fp16, auto, asm_layout=false）| T6×H2×HS64 → [B4,H2,HS/8,B16,8] | **PASS 位级**（16384 slot，含 -1 跳过 + 未触槽哨兵）|
| `aiter::concat_and_cache_mla` plain（pe_dim=50 非 8 对齐）| T6, lora512+pe50 | **PASS 位级**（35968 fp32 slot）|
| `aiter::concat_and_cache_mla` OPT（pe_dim=64，真实 MLA 形状）| T6, lora512+pe64 | **SILENT-NO-WRITE on gfx1030**（见下）|

**三层移植性判定**（dpp_scan 先例的正形）：
1. **默认面（plain kernel）**：位级干净
2. **OPT kernel（lora/pe 均 8 对齐时派发）**：`concat_and_cache_mla_opt_kernel` 的
   opus gmem V# 存储路径在 gfx1030 上**静默丢弃全部写入**——不 fault、不报错、
   哨兵原封不动。与既有 V# word3 架构知识吻合（opus 的 gmem 描述符面向 CDNA；
   gfx1030 需要 0x31014000 配置）。上游在 gfx942/950 上永不触发。**静默失效是最
   危险的移植雷区**——消费方若只看退出码会拿到全空 cache
3. **负对照（构造性）**：slot_mapping 含 -1（padding token），上游 kernel 守卫
   slot<0 跳过——哨兵在其"应写位置"原封不动即证明跳过承重；未触槽哨兵完整性
   同时证明无越界写

## Driver 调试史（诚实记录）

两处 driver 自身低级失误（i32 槽 memcpy 进 i64 张量只拷半字节；`T*4` 未随
dtype 改宽）各造成一轮假象——修正后位级全对。独立 checker 出错方向性再次
充当了"上游行为与假设不同"的提示器。

复现：`docker exec gfx-m1 bash <repo>/demos/algorithm/kv_cache_stack/scripts/build_run.sh`
（先跑 cmp ledger——逐字漂移即退出 1；再构建运行）
