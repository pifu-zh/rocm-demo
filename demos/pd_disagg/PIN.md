# demos/pd_disagg/ — PD 分离（Prefill/Decode disaggregation）搬迁线

**总目标轴**：低延迟（decode 不等 prefill 批；KV 传输与计算重叠）｜ 原则：主线逐字搬，支线灵活
**单卡现实**：机制级仿真循 `fused_gemm_rank_sim` 先例（单卡假 rank，实测为真实互连收益下界）

## 上游 pin（2026-12-12 定）

| 仓库 | tag | commit | 角色 |
|---|---|---|---|
| kvcache-ai/Mooncake | `v0.3.9` | `a00f75742469d6cc408bc5393b73c501e92dc74a` | **主线**（C++ transfer engine + KV store，与本仓库 C++ 同族）|
| vllm-project/vllm | `v0.19.1` | `b1388b1fbf5aaef47937fabe98931211684666a6` | 支线参考（Python KV-transfer connector 编排面）|

克隆位置：`~/workspace/src/mooncake`、`~/workspace/src/vllm`（shallow @ tag，容器内直连 GitHub）

## 主线机制模块清单（Mooncake v0.3.9，2026-12-12 对真实目录树核验）

1. **mooncake-transfer-engine**（src 共 5739 行 + include/）：
   - 主干：`transfer_engine{,.h,_impl,_c}.cpp/h`、`multi_transport`、`topology`、
     `transfer_metadata*`、`memory_location`、`config/common/error`
   - transport 层级（`src/transport/`，12 项）：**`hip_transport`（1085L：
     hip_transport.cpp 880 + event_pool 113 + stream_pool 92，`hipMemcpyAsync`
     + stream pool——AMD GPU 原生 KV transport，正中本仓库 HIP/ROCm 线）**、
     `tcp_transport`（单卡 loopback 仿真通道）、rdma/nvmeof/nvlink/
     intranode_nvlink/cxl/ascend/barex、`rpc_communicator`、`transport.cpp`
2. **mooncake-store**（src 848K）：KV cache 对象存储（allocator/
   allocation_strategy/cachelib_memory_allocator/client_buffer…）
3. **integration adapters**：`mooncake-integration/` 与 vLLM connector 对接（支线，Python）

## 剥离批次计划

- **批次 P1（下一批）**：transfer-engine 主干（include/ + src 主干 cpp）+
  `tcp_transport` + **`hip_transport`** + mooncake-common 依赖闭包，逐字入库；
  gfx1030 编译 + **单卡双进程仿真**（TCP loopback + hip_transport 写 GPU 页，
  fork 先于 HIP 调用的既有纪律），prefill 实例写 KV 页 → transfer → decode
  实例读回，位级对拍 + 带宽/延迟测量（下界声明）
- **批次 P2**：mooncake-store 侧（allocator/对象寻址）按需
- vLLM 支线：`vllm/distributed/kv_transfer/` connector 框架作编排参考（Python，
  不逐字）

## 状态

- [x] pin 定版（本文档）
- [x] 两 pin 浅克隆落地并核验 commit（mooncake @ a00f757 / vllm @ b1388b1）
- [x] 模块清单对真实目录树核验（本节）
- [x] P1 主线搬迁（2026-12-12：34+47 文件逐字 + hipify 胶水 + 双进程位级 PASS 2.4GB/s 下界）
- [x] 仿真 driver（pd_sim.cpp：P2PHANDSHAKE + TCP + 位级 0 mismatch）
- [x] P2 allocator 家族（2026-12-12：cachelib slab 栈 + offset_allocator，真实 KV 页负载 PASS，mooncake_store/）
- [x] P3 MasterService 对象寻址（2026-12-12：MountSegment/PutStart 落点/PutEnd/GetReplicaList + 三负对照 PASS，同目录 README P3 节）
- [x] P4 RPC 服务面（2026-12-12：mooncake_master 守护进程 verbatim + MasterClient 跨进程 RPC 全链 PASS；HA 面 stub 占位如实记录；ylt 重建 YLT_ENABLE_IBV）
- [x] vLLM 支线盘点（moriio_notes.md：mori.io 原语面 + 编排架构 + 与 mori lab 交汇）
- [x] mori.io 实装依赖（2026-12-12：依赖链 apt/git/pip 清单 + TCP 后端=SIM 模式判定（MORI_IO_SIM_ENABLE）+ **libmori_io.so 容器内构建成功**；剩余=全包 pip install（mori_cpp pybind））
- [x] 2b SDMA 并发实验（hardware/sdma_concurrency：copy-hidden 105%，机制前提成立）
