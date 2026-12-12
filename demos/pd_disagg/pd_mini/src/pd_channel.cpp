// SPDX-License-Identifier: Apache-2.0
// pd_channel.cpp — Instance 实现：TransferEngine（Mooncake P1）的组合封装
//
// 全部调用序列搬自已验证的 pd_sim.cpp（demos/pd_disagg/mooncake_transfer_engine）：
//   init("P2PHANDSHAKE", name, ip, 0) → registerLocalMemory → openSegment
//   → allocateBatchID → TransferRequest → submitTransfer → getTransferStatus 轮询
// P2P 语义（上游钉死，pd_sim 试错记录）：local_server_name 必须 "ip:port" 形态。
#include "pd_mini.h"

#include <glog/logging.h>

#include <chrono>
#include <thread>

#include "transfer_engine.h"

namespace pdm {

struct Instance::Impl {
    Role role;
    std::string local_name;
    mooncake::TransferEngine engine;
    mooncake::SegmentHandle peer = static_cast<mooncake::SegmentHandle>(-1);
    bool connected = false;

    Impl(Role r, const Options &opt)
        : role(r),
          local_name(opt.ip + ":0"),  // P2P 语义：server_name = "ip:port" 形态；
                                      // 端口 0 = 引擎自选（真实端口经 rpc_port()）
          engine(true, {}) {}
};

Instance::Instance(Role role, const Options &opt) : impl_(new Impl(role, opt)) {
    google::InitGoogleLogging("pd_mini");
    FLAGS_logtostderr = true;
    FLAGS_minloglevel = 3;  // ERROR only
    if (impl_->engine.init("P2PHANDSHAKE", impl_->local_name, opt.ip, 0)) {
        std::printf("[pd_mini] engine init FAILED (%s)\n",
                    impl_->local_name.c_str());
        std::exit(1);
    }
}

Instance::~Instance() { delete impl_; }

uint16_t Instance::rpc_port() const {
    return static_cast<uint16_t>(impl_->engine.getRpcPort());
}

bool Instance::expose(void *addr, size_t bytes, const std::string &location) {
    return impl_->engine.registerLocalMemory(addr, bytes, location) == 0;
}

bool Instance::connect(const std::string &peer_ip_port) {
    if (impl_->connected) return true;
    auto h = impl_->engine.openSegment(peer_ip_port);
    if (h == static_cast<mooncake::SegmentHandle>(-1)) return false;
    impl_->peer = h;
    impl_->connected = true;
    return true;
}

bool Instance::transfer(int opcode, void *local, uint64_t remote,
                        size_t bytes) {
    auto batch = impl_->engine.allocateBatchID(1);
    mooncake::TransferRequest req;
    req.opcode = static_cast<decltype(req.opcode)>(opcode);
    req.length = bytes;
    req.source = local;
    req.target_id = impl_->peer;
    req.target_offset = remote;
    req.advise_retry_cnt = 0;
    mooncake::Status s = impl_->engine.submitTransfer(batch, {req});
    if (!s.ok()) {
        LOG(ERROR) << "submitTransfer: " << s.ToString();
        impl_->engine.freeBatchID(batch);
        return false;
    }
    mooncake::TransferStatus st;
    do {
        s = impl_->engine.getTransferStatus(batch, 0, st);
        if (!s.ok() || st.s == mooncake::TransferStatusEnum::FAILED) {
            LOG(ERROR) << "transfer status: " << s.ToString();
            impl_->engine.freeBatchID(batch);
            return false;
        }
        std::this_thread::sleep_for(std::chrono::microseconds(200));
    } while (st.s != mooncake::TransferStatusEnum::COMPLETED);
    impl_->engine.freeBatchID(batch);
    return true;
}

bool Instance::push(const void *source, uint64_t remote_addr, size_t bytes) {
    return transfer(static_cast<int>(mooncake::TransferRequest::WRITE),
                    const_cast<void *>(source), remote_addr, bytes);
}

bool Instance::pull(uint64_t remote_addr, void *sink, size_t bytes) {
    return transfer(static_cast<int>(mooncake::TransferRequest::READ), sink,
                    remote_addr, bytes);
}

}  // namespace pdm
