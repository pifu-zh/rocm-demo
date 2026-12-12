# mooncake_transfer_engine — Mooncake v0.3.9 P1 主线搬迁（HARDWARE_PASS）

**类目**: pd_disagg ｜ **等级**: `HARDWARE_PASS`（双进程位级对拍 PASS + 实测带宽）
**上游**: Mooncake @ **v0.3.9**（`a00f757`，Apache-2.0）——**主线逐字搬迁**

## 入库清单（verbatim，台账 `results/cmp_ledger.txt` 全 OK）

- `include/`：transfer-engine 全头（transfer_engine/_impl/_c、multi_transport、
  topology、transfer_metadata(_plugin)、memory_location、transport/transport.h、
  common/base/status.h、**gpu_vendor/hip.h**（上游的 CUDA/HIP/MUSA 抽象层））
- `src/`：主干 cpp（transfer_engine{,_impl,_c}、multi_transport、topology、
  transfer_metadata*、memory_location、config）+ `common/base/status.cpp` +
  `transport/{transport.cpp, tcp_transport, rdma_transport, hip_transport}`
- `mooncake-common/`：default_config（主干零引用，胶水排除，仅存档）

## gfx1030 编译面（上游构建本义的动作，非改造）

- 上游 USE_HIP 构建 = **hipify-perl 转换**（`hipify_files`：verbatim 树保持 CUDA
  形态，转换发生在构建目录）+ `-DUSE_HIP -D__HIP_PLATFORM_AMD__`——胶水脚本
  `build_te.sh` 原样实现该机制
- transport 注册开关：`tcp`→`USE_TCP`；**`hip`→`USE_MNNVL + USE_HIP` 双守卫**。
  USE_MNNVL 会强制 init 要求 NVLink 系 transport（本机无 NVLink/HCA → init
  失败）——单卡现实下胶水只开 `-DUSE_TCP -DUSE_HIP`：init 无 HCA 时自动装
  TCP transport；**hip_transport.cpp 照常编译入库但 "hip" 协议分支不出线**
  （上游语义，如实保留）
- 系统依赖（容器 apt）：glog、jsoncpp、asio、numa、ibverbs、yaml-cpp、
  **yalantinglibs 0.5.7**（`ylt/coro_io` + `easylog`；mooncake dependencies.sh
  钉的版本）

## 双进程仿真 driver（`src/pd_sim.cpp`，支线胶水）

- 单卡单 GPU、**fork 先于任何 HIP 调用**（仓库纪律）；父 = decode（收方）、
  子 = prefill（发方）；双管道交换 {rpc_port, GPU 页地址}
- `TransferEngine::init("P2PHANDSHAKE", ...)`——**无 etcd 的 P2P 直连握手**
- 调用面顺序 = `mooncake-integration/transfer_engine_py.cpp` 的上游顺序：
  init → registerLocalMemory → openSegment → allocateBatchID →
  TransferRequest{WRITE} → submitTransfer → getTransferStatus 轮询
- 32MB KV 页 ×3 轮，prefill GPU 页 → TCP（DRAM staging `hipMemcpyDefault`）
  → decode GPU 页

## 结果（RX 6950 XT, ROCm 10.1, 2026-12-12）

```
[prefill] round0/1/2: 13.5-18.7 ms  1.8-2.5 GB/s
[decode] bitwise: 0/8388608 mismatches -> PASS
```

- 位级 0 mismatch：跨进程 GPU→GPU 页传输逐位正确
- 2.4 GB/s = **socket + DRAM 暂存的机制下界**；真实部署走 RDMA/nvlink，
  本数字只证明机制（握手、描述符交换、传输、状态轮询）不证明互联带宽

## 调试史（诚实记录，三条 P2P 语义都是逐条试错钉死的）

1. `USE_MNNVL` 定义时 init 强制 NVLink 系 transport → 本机必败；去掉后无
   HCA 自动走 TCP
2. init 第三参（ip_or_host_name）传空 → 对端 TCP resolve "Host not found"
3. **P2P 模式 local_server_name 必须 "ip:端口" 形态**——`getRpcMetaEntry`
   会把对端 server_name 直接 `parseHostNameWithPort`（上游语义：P2P 下节点
   名即地址）

复现：`docker exec gfx-m1 bash <repo>/demos/pd_disagg/mooncake_transfer_engine/scripts/build_run.sh`
