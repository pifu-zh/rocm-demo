// SPDX-License-Identifier: Apache-2.0
// pd_rpc_client.cpp — RPC 服务面 probe（P4，支线胶水）
//
// 与 P3 store_master_probe 的差异：P3 直接调用 MasterService 类（进程内），
// 本 probe 走**真 RPC 面**——mooncake_master 守护进程（master.cpp verbatim，
// ylt coro_rpc 服务端）+ MasterClient（ylt coro_rpc 客户端）跨进程
// PutStart/PutEnd/GetReplicaList/ExistKey。
//
// 前置：mooncake_master 已在 127.0.0.1:50051 监听（scripts/build_run.sh 负责
// 后台拉起）。
#include "master_client.h"

#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

namespace {
int g_fail = 0;
void check(bool ok, const char *what) {
    if (!ok) {
        ++g_fail;
        std::printf("  FAIL: %s\n", what);
    }
}
}  // namespace

int main() {
    mooncake::UUID client_id{10, 0};
    mooncake::MasterClient client(client_id);
    auto conn = client.Connect("127.0.0.1:50051");
    check(conn == mooncake::ErrorCode::OK, "Connect to master");
    std::printf("connected: %s\n",
                conn == mooncake::ErrorCode::OK ? "OK" : "FAIL");
    if (conn != mooncake::ErrorCode::OK) return 1;

    // RPC 挂段（段描述 = 本进程将暴露的缓冲；RPC 面 probe 不做数据面）
    mooncake::Segment seg;
    seg.id = mooncake::UUID{11, 0};
    seg.name = "rpc_probe_seg";
    seg.base = 0x1000;  // 描述性地址（无数据面数据），仅验证 RPC 寻址
    seg.size = 64ull << 20;
    seg.protocol = "tcp";
    auto mounted = client.MountSegment(seg);
    check(mounted.has_value(), "MountSegment over RPC");

    // RPC PutStart/PutEnd/GetReplicaList/ExistKey
    mooncake::ReplicateConfig cfg;
    cfg.replica_num = 1;
    const std::string key = "rpc_probe_obj";
    auto put = client.PutStart(key, {9216}, cfg);
    check(put.has_value(), "PutStart over RPC");
    if (put.has_value()) {
        const auto &bd = std::get<mooncake::MemoryDescriptor>(
                             put.value()[0].descriptor_variant)
                             .buffer_descriptor;
        std::printf("PutStart over RPC: buffer_address_=0x%lx size=%u\n",
                    (unsigned long)bd.buffer_address_, bd.size_);
    }
    auto end = client.PutEnd(key, mooncake::ReplicaType::MEMORY);
    check(end.has_value(), "PutEnd over RPC");

    auto rl = client.GetReplicaList(key);
    check(rl.has_value(), "GetReplicaList over RPC");
    if (rl.has_value()) {
        const auto &bd = std::get<mooncake::MemoryDescriptor>(
                             rl.value().replicas[0].descriptor_variant)
                             .buffer_descriptor;
        std::printf("GetReplicaList over RPC: addr=0x%lx\n",
                    (unsigned long)bd.buffer_address_);
    }

    auto exist = client.ExistKey(key);
    check(exist.has_value() && exist.value() == true, "ExistKey over RPC");

    // 负对照（跨进程）
    auto missing = client.GetReplicaList("no_such_key");
    check(!missing.has_value() &&
              missing.error() == mooncake::ErrorCode::OBJECT_NOT_FOUND,
          "missing key -> OBJECT_NOT_FOUND over RPC");

    std::printf("pd_rpc_client: %s\n", g_fail ? "FAIL" : "PASS");
    return g_fail ? 1 : 0;
}
