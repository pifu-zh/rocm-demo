// SPDX-License-Identifier: Apache-2.0
// store_master_probe.cpp — MasterService 对象寻址大脑的 P3 driver
//
// 上游调用面（mooncake-store master_service.h）：
//   MountSegment → PutStart(得 Replica::Descriptor.buffer_address_ = 对象落点)
//   → [应用把数据写进该地址——P1 的 pd_sim / hip_transport 就是干这个的]
//   → PutEnd → GetReplicaList(读者按同一地址取)
//
// 验证：
//   1. PutStart 的落点必须落在挂载段范围内、各对象互不重叠
//   2. 写入 → PutEnd → GetReplicaList 后数据仍在（寻址 ↔ 存储一致性）
//   3. 负对照：不存在 key → OBJECT_NOT_FOUND；重复 PutStart → OBJECT_EXISTS；
//      PutRevoke 撤销后 ExistKey=false
#include "master_service.h"

#include <cstdio>
#include <cstdlib>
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
constexpr size_t SEG_BYTES = 64ull << 20;
constexpr size_t OBJ_BYTES = 9216;  // aiter MLA 页
}  // namespace

int main() {
    mooncake::MasterService svc;

    // ---- 挂载一段真实宿主内存（单卡现实：段=本进程映射的 GPU/主机页）----
    void *seg_base = std::malloc(SEG_BYTES);
    check(seg_base != nullptr, "segment malloc");
    std::memset(seg_base, 0, SEG_BYTES);

    mooncake::UUID client_id{1, 0};
    mooncake::Segment seg;
    seg.id = mooncake::UUID{2, 0};
    seg.name = "seg0";
    seg.base = reinterpret_cast<uintptr_t>(seg_base);
    seg.size = SEG_BYTES;
    seg.protocol = "tcp";
    auto mounted = svc.MountSegment(seg, client_id);
    check(mounted.has_value(), "MountSegment");
    std::printf("segment mounted: base=0x%lx size=%zuMB\n",
                (unsigned long)seg.base, SEG_BYTES >> 20);

    // ---- 三个对象的 PutStart → 落点检查 → 写入 → PutEnd ----
    std::vector<std::string> keys = {"obj_kv_page_0", "obj_kv_page_1",
                                     "obj_kv_page_2"};
    std::vector<uintptr_t> addrs;
    mooncake::ReplicateConfig cfg;
    cfg.replica_num = 1;
    for (int k = 0; k < 3; ++k) {
        auto put = svc.PutStart(client_id, keys[k], OBJ_BYTES, cfg);
        check(put.has_value(), ("PutStart " + keys[k]).c_str());
        if (!put.has_value()) continue;
        const auto &desc = put.value()[0];
        check(desc.is_memory_replica(), "replica is memory type");
        const auto &bd = std::get<mooncake::MemoryDescriptor>(
                             desc.descriptor_variant)
                             .buffer_descriptor;
        check(bd.buffer_address_ >= seg.base &&
                  bd.buffer_address_ + OBJ_BYTES <= seg.base + SEG_BYTES,
              "PutStart address within mounted segment");
        for (uintptr_t prev : addrs)
            check(bd.buffer_address_ + OBJ_BYTES <= prev ||
                      bd.buffer_address_ >= prev + OBJ_BYTES,
                  "object placements do not overlap");
        addrs.push_back(bd.buffer_address_);
        // 应用写入（这里就是 P1 pd_sim 的传输目标地址）
        std::memset(reinterpret_cast<void *>(bd.buffer_address_),
                    0xA0 + k, OBJ_BYTES);
        auto end = svc.PutEnd(client_id, keys[k],
                              mooncake::ReplicaType::MEMORY);
        check(end.has_value(), ("PutEnd " + keys[k]).c_str());
    }
    std::printf("3 objects put: addrs = 0x%lx 0x%lx 0x%lx\n",
                (unsigned long)addrs[0], (unsigned long)addrs[1],
                (unsigned long)addrs[2]);

    // ---- GetReplicaList：读者按同一地址取，数据仍在 ----
    for (int k = 0; k < 3; ++k) {
        auto rl = svc.GetReplicaList(keys[k]);
        check(rl.has_value(), ("GetReplicaList " + keys[k]).c_str());
        if (!rl.has_value()) continue;
        const auto &desc = rl.value().replicas[0];
        const auto &bd = std::get<mooncake::MemoryDescriptor>(
                             desc.descriptor_variant)
                             .buffer_descriptor;
        check(bd.buffer_address_ == addrs[k], "replica address == put address");
        const unsigned char *p =
            reinterpret_cast<const unsigned char *>(bd.buffer_address_);
        bool data_ok = true;
        for (size_t i = 0; i < OBJ_BYTES; ++i)
            if (p[i] != static_cast<unsigned char>(0xA0 + k)) { data_ok = false; break; }
        check(data_ok, "object bytes still present at addressed location");
    }
    std::printf("GetReplicaList x3: addresses stable + bytes present\n");

    // ---- 负对照 ----
    auto missing = svc.GetReplicaList("no_such_key");
    check(missing.has_value() == false &&
              missing.error() == mooncake::ErrorCode::OBJECT_NOT_FOUND,
          "missing key -> OBJECT_NOT_FOUND");
    auto dup = svc.PutStart(client_id, keys[0], OBJ_BYTES, cfg);
    check(dup.has_value() == false &&
              dup.error() == mooncake::ErrorCode::OBJECT_ALREADY_EXISTS,
          "duplicate PutStart -> OBJECT_EXISTS");
    auto exist = svc.ExistKey(keys[1]);
    check(exist.has_value() && exist.value() == true, "ExistKey(obj1) true");

    // ---- PutRevoke：撤销一个"仍在 PUTTING"的对象 → 对象消失 ----
    // （上游语义：PutRevoke 只对 PUTTING 状态有效——对已 PutEnd 的 COMPLETE
    //   对象撤销返回 invalid_replica_status，首轮 driver 即踩此错）
    const std::string revoking = "obj_kv_putting";
    auto put_start = svc.PutStart(client_id, revoking, OBJ_BYTES, cfg);
    check(put_start.has_value(), "PutStart obj_kv_putting");
    auto rev = svc.PutRevoke(client_id, revoking,
                             mooncake::ReplicaType::MEMORY);
    check(rev.has_value(), "PutRevoke on PUTTING object");
    auto gone = svc.ExistKey(revoking);
    check(gone.has_value() && gone.value() == false,
          "revoked key -> ExistKey false");
    std::printf("negative controls: NOT_FOUND / OBJECT_ALREADY_EXISTS / revoke-on-PUTTING verified\n");

    std::free(seg_base);
    std::printf("store_master_probe: %s\n", g_fail ? "FAIL" : "PASS");
    return g_fail ? 1 : 0;
}
