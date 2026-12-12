# demos/pd_disagg/ — PD 分离（Prefill/Decode disaggregation）搬迁线

**总目标轴**：低延迟（decode 不等 prefill 批；KV 传输与计算重叠）｜ 原则：主线逐字搬，支线灵活
**单卡现实**：机制级仿真循 `fused_gemm_rank_sim` 先例（单卡假 rank，实测为真实互连收益下界）

## 上游 pin（2026-12-12 定）

| 仓库 | tag | commit | 角色 |
|---|---|---|---|
| kvcache-ai/Mooncake | `v0.3.9` | `a00f75742469d6cc408bc5393b73c501e92dc74a` | **主线**（C++ transfer engine + KV store，与本仓库 C++ 同族）|
| vllm-project/vllm | `v0.19.1` | `b1388b1fbf5aaef47937fabe98931211684666a6` | 支线参考（Python KV-transfer connector 编排面）|

克隆位置：`~/workspace/src/mooncake`、`~/workspace/src/vllm`（shallow @ tag，容器内直连 GitHub）

## 主线机制模块清单（Mooncake v0.3.9，待逐库对路径）

1. **mooncake-transfer-engine**：`TransferEngine` API + transport 层级
   （TCP / RDMA / nvmeof）+ transfer_task/metadata——PD 间 KV 批量传输的核心
2. **mooncake-store**：KV cache 对象存储（master/allocator/segment 管理）
3. **integration adapters**：与 vLLM connector 的对接面（支线参考，Python）

## 剥离批次计划

- **批次 P1**：transfer-engine 主干头文件 + TCP transport（单卡 loopback 可仿真——
  同机双进程即假 prefill/decode 实例，无需真实 RDMA 硬件）
- **批次 P2**：store 侧（对象寻址 + allocator）按需
- **仿真 driver**：单卡双进程（fork 先于 HIP 调用的既有纪律），prefill 实例写 KV
  页 → transfer → decode 实例读回，位级对拍 + 带宽/延迟测量（下界声明）

## 状态

- [x] pin 定版（本文档）
- [x] 浅克隆完成
- [ ] P1 主线搬迁（下一批）
