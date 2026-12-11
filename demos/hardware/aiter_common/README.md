# aiter_common — aiter 公共头链逐字剥离（hip_common + enum + logger + ck_tile_shim）

**类目**: hardware · **验证级别**: SOURCE_VERIFIED + HARDWARE_PASS
**上游**: `aiter/csrc/include/{aiter_hip_common.h, aiter_enum.h, aiter_logger.h,
ck_tile_shim.h}` @ `1eab5ae12`（MIT），四文件 `cmp` 字节相同
**结果**: 见 `results/RESULTS.md`

## 模块内容（732+103+1874+631 = 3340 行）

aiter 全库的公共底座：`WarpSizeValue`/`WARP_SIZE`、`AITER_CHECK`/
`check_fail`/`AiterThrowGuard`（throw/abort 双模）、`get_gpu_arch`/
`get_num_cu_func`/`is_fp8_ocp_arch` 宿主探测、`HIP_CALL`、aiter_enum 单一
事实源（enum.py 解析源）、aiter_logger（Python logging 对齐的 env 级别）、
ck_tile_shim（ENABLE_CK 未定义时的 ck_tile 替身）。

## Driver 验证

device WARP_SIZE、宿主 arch/CU 探测、Guard 双模 + 消息格式、logger env
级别（DEBUG=10/缺省=20）。

## Build & Run

```bash
cd demos/hardware/aiter_common && bash scripts/build_run.sh
```

## License

四文件上游 MIT 原文逐字保留。driver/脚本：Apache-2.0。
