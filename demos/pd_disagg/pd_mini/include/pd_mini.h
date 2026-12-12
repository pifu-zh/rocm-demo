// SPDX-License-Identifier: Apache-2.0
// pd_mini.h — 小型 PD 分离库公共面（L1 组合层）
//
// 组合关系（全部为已逐字入库并单独验证的上游件，本库只是薄封装）：
//   L0  TransferEngine（Mooncake v0.3.9，TCP transport + P2PHANDSHAKE 无 etcd）
//       —— 数据面：跨进程 GPU/主机页 WRITE/READ（pd_sim 已证位级正确、2.4GB/s）
//   L2  语义（借 vLLM moriio 编排）：页句柄带外交换 + offset 式推送 + 完成轮询
//
// 契约：
//   - fork 必须先于任何 pdm 调用（HIP/KFD 初始化顺序纪律）
//   - Channel 是"一对 prefill/decode"的连接；两侧各持一个实例
//   - 页句柄（uint64_t）= 对端 registerLocalMemory 后的**绝对地址**，带外交换
//     （管道/文件均可——pd_sim 用管道；本库不内建元数据服务）
//   - 独占 GPU 纪律延续
#pragma once

#include <cstddef>
#include <cstdint>
#include <string>

namespace pdm {

enum class Role { Prefill, Decode };

struct Options {
    std::string ip = "127.0.0.1";  // 本机可达地址（init 直传引擎，P2P 语义）
    std::string name_prefix = "pdm";
};

// 单进程实例：封装 TransferEngine 生命周期（Mooncake P1 层）
class Instance {
   public:
    explicit Instance(Role role, const Options &opt = {});
    ~Instance();
    Instance(const Instance &) = delete;
    Instance &operator=(const Instance &) = delete;

    uint16_t rpc_port() const;

    // 把一块本进程内存注册为"远端可见页"（Mooncake registerLocalMemory，
    // location="hip:0"（GPU 页）或 "cpu:0"（主机页）由调用方声明）
    bool expose(void *addr, size_t bytes, const std::string &location);

    // 连接对端（segment_name = "ip:rpc_port"，P2P 直连握手）
    bool connect(const std::string &peer_ip_port);

    // 数据面：WRITE = 本地 source → 对端 remote_addr；READ = 反向
    // 阻塞至传输完成（内部轮询 getTransferStatus）
    bool push(const void *source, uint64_t remote_addr, size_t bytes);
    bool pull(uint64_t remote_addr, void *sink, size_t bytes);

   private:
    struct Impl;
    bool transfer(int opcode, void *local, uint64_t remote, size_t bytes);
    Impl *impl_;
};

}  // namespace pdm
