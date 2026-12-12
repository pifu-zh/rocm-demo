# moriio 详读笔记 — vLLM v0.19.1 的 mori.io PD 分离编排（支线参考件）

**对象**: `vllm/distributed/kv_transfer/kv_connector/v1/moriio/`（2501 行）
`moriio_connector.py` 1563 + `moriio_engine.py` 616 + `moriio_common.py` 322
**性质**: 支线参考（Python 编排层，不逐字搬迁）；`import mori.io` = ROCm/mori 的
Python IO API——**与 mori lab（~/workspace/src/mori）同源**，本笔记是两线的交汇点

## mori.io 原语面（从 connector 用法提炼）

| 原语 | 用法 |
|---|---|
| `IOEngine` | 传输引擎句柄（每实例一个）|
| `IOEngine.create_backend(type, RdmaBackendConfig)` | RDMA 后端：`(qp_per_transfer, post_batch_size, num_workers, PollCqMode.POLLING)`——env 旋钮 `VLLM_MORIIO_QP_PER_TRANSFER / _POST_BATCH_SIZE / _NUM_WORKERS` |
| `EngineDesc.pack()/unpack()` | 引擎元数据带外交换（zmq 传字节）|
| `engine.register_remote_engine(EngineDesc)` | 对端引擎注册 |
| `engine.register_torch_tensor(tensor)` → `MemoryDesc` | **直接吃 torch 张量**，返回可 pack 的内存描述 |
| `engine.create_session(local_MemoryDesc, remote_MemoryDesc)` | 建立 IO 会话 |
| `engine.allocate_transfer_uid()` | 传输 uid |
| `session.batch_read/batch_write(local_offset, remote_offset, size, uid)` / `session.write(...)` | **offset 式传输**（注册一次大块，之后按字节偏移搬）|
| `transfer_status` | 状态轮询对象 |

## 编排架构

1. **双角色**：`ROLE.PRODUCER`（prefill）/ `ROLE.CONSUMER`（decode），
   `set_role()` 标记；`MoRIIOMode.WRITE` 模式下 decode 只做本地补算
2. **元数据带外通道 = zmq**：`make_zmq_path("tcp", host, port)`；端口 =
   base + `get_port_offset(dp_rank, tp_rank)`——**TP/DP 拓扑感知的端口分配**
   （多卡 prefill/decode 池各 rank 有独立通知端口）
3. **内存注册策略**：`register_kv_caches` 把每层 KV cache 张量逐个
   `register_torch_tensor` → `layer_name_to_local_kv_cache_metadata[layer]`
   字典。MLA（3 维 [num_blocks, block_size, latent]）每层 1 个 region；
   MHA（[2, num_blocks, bs, h, d]）每层 2 个（K/V 分注册）
4. **会话组织**：`create_session(local_desc, remote_desc)` 每（层组×对端）一个，
   `sessions` 列表持有
5. **传输流**：decode `get_num_new_matched_tokens` 异步拉取（返回
   `(num_tokens, async=True)`）；chunked prefill 在**末 chunk 内逐层传输**
   （layer-wise access within final chunk）；`batch_write(local_off,
   remote_off, len, uid)` + status 追加轮询
6. **完成通知**：zmq `send_notify(req_ids...)` → 对端 `done_req_ids` 集合
   ——decode 消费完某请求的 KV 即通知 prefill 释放（prefill 侧内存回收依据）
7. **模型特化**：Llama4 local-attention 每层 block_window（`block_window_per_layer`）

## 对准三轴的可借鉴点

- **高带宽**：`batch_read/write` + qp_per_transfer + post_batch_size + CQ
  POLLING——RDMA 语义的批量流水，传输粒度=字节偏移而非逐请求描述符
- **低延迟**：一次注册永久会话（offset 会话零每请求 setup）；decode 异步
  拉取与 scheduler 步解耦；消费完成通知驱动 prefill 即时回收
- **资源**：MemoryDesc 注册一次全池复用；uid 轻量追踪；通知即回收
  （prefill 侧 KV 生命周期 = decode 消费窗口）

## 与本仓库两线的衔接

- **mori lab**（~/workspace/src/mori）：mori.io 是 mori 上游的 Python IO API
  ——mori lab 的架构学（EP dispatch/集合通信）是其传输底座的同源知识
- **Mooncake P1/P2**（本目录）：同为 PD 传输底座——Mooncake=C++ transfer
  engine（TCP/RDMA/hip transport），mori.io=RDMA-first Python API；
  vLLM 同一 connector 框架可换底座（base.py 契约）
- **单卡仿真**：mori.io 的 RDMA 后端单卡不可用；机制级仿真循
  `mooncake_transfer_engine/pd_sim.cpp` 先例（单卡双进程 + loopback）

## 实装依赖判定（2026-12-12，容器内实测）

**mori.io 来源** = mori 上游仓库的 python 包（`python/mori/io/`，`from mori import
cpp as mori_cpp`——pybind 模块 `mori_cpp` 由 `src/pybind/pybind_io.cpp` 等
经 setup.py→CMake 构建）。本仓库已有 pin 的克隆：`~/workspace/src/mori/upstream/mori`
@ c5bdc391（子模块 spdlog/msgpack-c 需 `git submodule update --init`，
容器内 git 需先 `safe.directory` 配置）。

**后端矩阵与单卡可行性**（`python/mori/io/engine.py` + `include/mori/io/backend.hpp`）：

| BackendType | 依赖 | 单卡可用性 |
|---|---|---|
| RDMA | IB 硬件 + verbs | ✗（无 RDMA 网卡）|
| XGMI | MI 系列 GPU 拓扑 | ✗（gfx1030 无 XGMI）|
| FABRIC | MI300 fabric | ✗ |
| OFI | libfabric（apt 可装）| 硬件依赖同 RDMA |
| **TCP** | 无硬件 | ✓ **但仅仿真模式**——backend.hpp:123 原话
  "Only creatable in simulation mode (MORI_IO_SIM_ENABLE=1); there is no
  hardware TCP backend" |

**实装链（已验证到 libmori_io.so 构建成功）**：
```
apt: libpci-dev libfabric-dev libboost-dev libgflags-dev（+ P1 已装的 ylt-IBV/asio）
pip: pybind11（--break-system-packages）
git: 3rdparty 子模块（spdlog/msgpack-c 等）
cmake -DMORI_IO_SIM_ENABLE=1 -DBUILD_IO=ON -DBUILD_APPLICATION=ON \
      -DBUILD_TESTS=OFF -DUSE_ROCM=ON ...
→ libmori_io.so（2.0MB，本容器已构建产出）
```
- 构建要点：`BUILD_APPLICATION=ON` 是 **libmori_io.so 的硬链接依赖**
  （关掉则 `-lmori_application` 链接失败）；BUILD_TESTS=OFF（tests 拉
  application 符号会先炸）
- 全包 `pip install .`（mori_cpp pybind）为剩余一步——构建时间较长，
  依赖已全部就位
- 实装后 moriio 编排可跑 **TCP 仿真底座**（无 RDMA 硬件）——与 mori lab
  的 io_sim_model 同机制（控制面真实+数据面模型）
