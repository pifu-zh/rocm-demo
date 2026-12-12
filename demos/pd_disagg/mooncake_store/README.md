# mooncake_store — Mooncake v0.3.9 P2 主线搬迁：allocator 家族（HARDWARE_PASS）

**类目**: pd_disagg ｜ **等级**: `HARDWARE_PASS`（5/5 稳定 PASS + 哨兵完整性 + churn 碎片化实测）
**上游**: Mooncake @ **v0.3.9**（`a00f757`）——**主线逐字搬迁**（台账 `results/cmp_ledger.txt` 全 OK）

## 入库清单（verbatim）

- allocator 家族：`allocator.h`（BufferAllocator 基类）、`allocation_strategy.h`、
  `replica.h`、`types.h`、`mutex.h`、`eviction_strategy.h`、`utils.h`/`rpc_types.h`
  （offset_allocator.cpp 的头网）、`utils/`
- **cachelib slab 栈**：`cachelib_memory_allocator/`（Slab/MemoryAllocator/
  MemoryPool/MemoryPoolManager/SlabAllocator/AllocationClass + common/ + 内嵌
  fmt/folly 副本 + fake_include）——Mooncake store GPU 内存池的生产机制
- **offset_allocator**（头文件即实现的 64-bit 位场分配器 + mooncake 包装 cpp）
- 胶水排除（逐字保留在树、不编译）：`allocator.cpp`（拖 master 指标机头网）、
  `default_config`（同 P1）

## 编译面

- **纯宿主代码用 g++**（上游 host 件本就是 gcc 构建）——clang/hipcc 有 vendored
  fmt 的 consteval 冲突（`FMT_COMPILE` 字符串在 clang20 下报 "not a constant
  expression"），gcc 无此问题
- 系统依赖新增：**boost**（task_manager.h 的 functional/hash）、ylt（同 P1）
- `types.h` 的 `libetcd_wrapper.h`（Go CGO wrapper）在 `#ifdef STORE_USE_ETCD`
  守卫内——不定义即无需 Go 工具链

## Driver 结果（2026-12-12，5/5 稳定）

真实 KV 页形状（aiter MLA 页 9216B = 16 slot × 576B）：

```
[cachelib] 8000 allocs of 9216B: 8000 ok, 55.7M allocs/s
[cachelib] slab-tail sentinels: intact（slab 边界哨兵未被越界触碰）
[cachelib] churn: 释放一半→回填 0/4000 fail, 61.7M allocs/s
[offset]   8000 allocs of 9216B: 8000 ok, 30.7M allocs/s（RAII handle 半释放）
```

- **slab-tail 哨兵完整性**：slab 划分无越界写（分配器正确性的空间证据）
- **churn 零失败**：释放一半制造空洞后全量回填——slab size-class 抗碎片
- 首轮随 ASLR 偶发 abort 的根因 = driver 自己假设 slab 4MB，上游
  **`Slab::kNumSlabBits = 24`（16MB）** 对齐校验——修为常量后 5/5 稳定

复现：`docker exec gfx-m1 bash <repo>/demos/pd_disagg/mooncake_store/scripts/build_run.sh`

## P3：MasterService 对象寻址大脑（`src/store_master_probe.cpp`）

**主线扩展**（上游 master_service.h 977L 头 + 2250L 实现，verbatim 闭包追加
segment/task_manager/utils/types/master_metric_manager cpp）：

```
MountSegment(64MB 宿主段) → 3×PutStart(9216B) → 落点全部在段内且互不重叠
→ 应用写入 → PutEnd → GetReplicaList 地址稳定 + 字节仍在
负对照：NOT_FOUND / OBJECT_ALREADY_EXISTS / revoke-on-PUTTING→ExistKey=false
```

- **对象寻址大脑 = "PutStart 给你落点地址"**：`Replica::Descriptor` 的
  `buffer_descriptor.buffer_address_` 就是 P1 pd_sim 里传输的远端目标地址——
  P2 allocator 家族（分配）+ P3 MasterService（寻址）+ P1 transfer（搬运）
  = store 的完整 KV 对象生命周期
- **上游语义钉死**：`PutRevoke` 只对 PUTTING 状态对象有效（对已 PutEnd 的
  COMPLETE 对象撤销 → invalid_replica_status，首轮 driver 即踩，上游日志直说）；
  重复 PutStart → `OBJECT_ALREADY_EXISTS`
- 依赖新增：boost（task_manager 的 functional/hash）

## P4：RPC 服务面（mooncake_master 守护进程 + MasterClient 跨进程）

master.cpp **verbatim 即上游 main**（gflags 配置 + ylt coro_rpc_server +
RegisterRpcService）——`mooncake_master --rpc_port 50051` 守护进程 +
`MasterClient`（coro_rpc 客户端）跨进程全链：

```
Connect → MountSegment(RPC) → PutStart(RPC, 返回落点) → PutEnd(RPC)
→ GetReplicaList(RPC) → ExistKey → NOT_FOUND 负对照（全走真 RPC 协议）
```

- 依赖旗标：`-DYLT_ENABLE_IBV`（ylt 0.5.7 需以 IBV 选项重建——master.cpp
  的 `init_ibv()` 调用在该守卫内；链接 `-libverbs`）
- **HA 面以符号 stub 占位**（`ha_glue_stub.cpp`，支线胶水如实记录）：
  MasterServiceSupervisor 定义在 ha_helper.cpp → etcd_helper.h → Go CGO
  wrapper（Go 工具链）；单卡非 HA 运行不触达该分支，stub 仅使链接通过
- version.h 由 CMake 模板 substitute 生成（胶水生成物，台账排除）

复现同上：`scripts/build_run.sh` 全流程含 P4 段。
