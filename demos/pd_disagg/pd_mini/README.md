# pd_mini — 小型 PD 分离库（L1 组合层，HARDWARE_PASS）

**类目**: pd_disagg ｜ **等级**: `HARDWARE_PASS`（WRITE+READ 双向位级全对）
**性质**: **支线胶水**（薄组合层，非逐字搬迁）——组合的全部底层件均为已逐字
入库并各自验证过的上游实现

## 组合关系

```
L0  TransferEngine（Mooncake v0.3.9，TCP + P2PHANDSHAKE 无 etcd）   ← P1 逐字
    MemoryPool 家族（cachelib slab 栈 + offset_allocator）          ← P2 逐字
    MasterService 对象寻址 + RPC 服务面                              ← P3/P4 逐字
L1  pd_mini（本库，~250 行）：
    pdm::Instance — 引擎生命周期 / expose（注册页）/ connect（P2P 握手）
                  / push（WRITE）/ pull（READ）/ 完成轮询
L2  语义借 vLLM moriio 编排：页句柄带外交换 + offset 式推送 + 完成轮询
```

## 公共 API（include/pd_mini.h）

```cpp
pdm::Instance inst(pdm::Role::Prefill);          // fork 先于一切 pdm/HIP 调用
inst.expose(page, bytes, "hip:0");               // 注册页（GPU="hip:0"/主机="cpu:0"）
inst.connect("127.0.0.1:<decode_rpc_port>");     // P2P 直连握手
inst.push(local_page, remote_page_addr, bytes);  // WRITE（阻塞至完成）
inst.pull(remote_page_addr, local_page, bytes);  // READ（反向）
```

页句柄 = 对端 expose 后的**绝对地址**，带外交换（库不内建元数据服务——小型
裁剪声明：无 HA/etcd/disk replica/中央 master）。

## 验证（RX 6950 XT, ROCm 10.1, 2026-12-12）

双进程端到端（fork 先于 HIP 纪律），32MB KV 页：

```
push（WRITE）×3 轮：位级 0/8388608 mismatch，2.5 GB/s（socket+DRAM 下界）
pull（READ）反向   ：位级 0/8388608 mismatch   ← pd_sim 未覆盖的新方向
```

## 构建注意

- **hipcc 对 .o/.a 输入会当源码解析**——库源与 driver 单次 hipcc 调用合并
  编译，transfer-engine 闭包经 `-L <TE>/build -lte` 引入
- pd_channel.cpp（宿主件）与 driver（HIP 件）可同批编译：hipcc 会为 .cpp
  加 ROCm 头路径

复现：`docker exec gfx-m1 bash <repo>/demos/pd_disagg/pd_mini/scripts/build_run.sh`
