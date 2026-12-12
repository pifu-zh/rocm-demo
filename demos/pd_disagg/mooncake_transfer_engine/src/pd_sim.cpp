// SPDX-License-Identifier: Apache-2.0
// pd_sim.cpp — 单卡双进程 PD 分离机制仿真（Mooncake v0.3.9 主线搬迁的 driver）
//
// 结构（遵循仓库纪律：fork 必须先于任何 HIP 调用）：
//   父进程 = decode 实例（KV 页接收方），子进程 = prefill 实例（发送方）
//   TransferEngine init("P2PHANDSHAKE", ...) —— 无 etcd 的 P2P 直连握手
//   prefill: hipMalloc KV 页 → 位模式填充 → registerLocalMemory("hip:0")
//            → openSegment("127.0.0.1:<decode_rpc_port>")
//            → WRITE（source=prefill GPU 页, target_offset=decode GPU 页）
//   decode : 回读位级对拍（同机 HBM/socket，测得带宽为真实互连下界）
//
// 上游调用面顺序（mooncake-integration/transfer_engine_py.cpp）：
//   TransferEngine(true, {}) -> init -> registerLocalMemory -> openSegment
//   -> allocateBatchID -> TransferRequest{WRITE} -> submitTransfer
//   -> getTransferStatus 轮询
#include <hip/hip_runtime.h>

#include <glog/logging.h>

#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <thread>
#include <vector>

#include "transfer_engine.h"

#define HIP_CHECK(x)                                                             \
    do {                                                                         \
        const hipError_t e_ = (x);                                               \
        if (e_ != hipSuccess) {                                                  \
            std::printf("HIP error %s at %d\n", hipGetErrorString(e_), __LINE__);\
            std::exit(1);                                                        \
        }                                                                        \
    } while (0)

namespace {
constexpr size_t PAGE_BYTES = 32ull << 20;  // 32MB KV 页
constexpr int ROUNDS = 3;
constexpr uint32_t SEED = 20261212;

uint32_t pat(size_t i) {
    uint32_t x = static_cast<uint32_t>(i) * 2654435761u ^ SEED;
    return (x >> 7) | (x << 25);
}

void fill_page(float *host, size_t n_floats) {
    for (size_t i = 0; i < n_floats; ++i)
        host[i] = static_cast<float>(pat(i) & 0xFFFFFF) / 16777216.0f;
}
}  // namespace

int main(int argc, char **argv) {
    google::InitGoogleLogging(argv[0]);
    FLAGS_logtostderr = true;
    FLAGS_minloglevel = 2;  // 收敛 glog 噪音，只留 ERROR

    int c2p[2], p2c[2];  // child→parent, parent→child
    if (pipe(c2p) || pipe(p2c)) {
        std::perror("pipe");
        return 1;
    }

    // fork 先于任何 HIP 调用
    pid_t pid = fork();
    if (pid < 0) {
        std::perror("fork");
        return 1;
    }

    if (pid == 0) {
        // ---------------- prefill（子进程，发送方）----------------
        close(c2p[0]);
        close(p2c[1]);
        mooncake::TransferEngine engine(true, {});
        if (engine.init("P2PHANDSHAKE", "127.0.0.1:0", "127.0.0.1", 0)) {
            std::printf("[prefill] engine init FAILED\n");
            return 1;
        }
        std::printf("[prefill] rpc_port=%d\n", engine.getRpcPort());

        float *page = nullptr;
        HIP_CHECK(hipMalloc((void **)&page, PAGE_BYTES));
        std::vector<float> hpage(PAGE_BYTES / 4);
        fill_page(hpage.data(), hpage.size());
        HIP_CHECK(hipMemcpy(page, hpage.data(), PAGE_BYTES, hipMemcpyHostToDevice));
        if (engine.registerLocalMemory(page, PAGE_BYTES, "hip:0")) {
            std::printf("[prefill] registerLocalMemory FAILED\n");
            return 1;
        }

        // 告知 decode 自己的 rpc_port
        uint64_t hello = static_cast<uint64_t>(engine.getRpcPort());
        if (write(c2p[1], &hello, sizeof(hello)) != sizeof(hello)) return 1;

        // 等 decode 就绪并读取 decode 的 {rpc_port, page_addr}
        uint64_t msg[2];
        if (read(p2c[0], msg, sizeof(msg)) != sizeof(msg)) return 1;
        const std::string decode_seg =
            "127.0.0.1:" + std::to_string(static_cast<int>(msg[0]));
        const uintptr_t decode_page = static_cast<uintptr_t>(msg[1]);
        std::printf("[prefill] decode seg=%s page=0x%lx\n", decode_seg.c_str(),
                    (unsigned long)decode_page);

        auto handle = engine.openSegment(decode_seg);
        if (handle == (mooncake::SegmentHandle)-1) {
            std::printf("[prefill] openSegment FAILED\n");
            return 1;
        }

        double best = 0;
        for (int r = 0; r < ROUNDS; ++r) {
            auto batch = engine.allocateBatchID(1);
            mooncake::TransferRequest req;
            req.opcode = mooncake::TransferRequest::WRITE;
            req.length = PAGE_BYTES;
            req.source = page;
            req.target_id = handle;
            req.target_offset = decode_page;
            req.advise_retry_cnt = 0;
            auto t0 = std::chrono::steady_clock::now();
            mooncake::Status s = engine.submitTransfer(batch, {req});
            if (!s.ok()) {
                std::printf("[prefill] submitTransfer failed: %s\n",
                            s.ToString().c_str());
                return 1;
            }
            mooncake::TransferStatus st;
            do {
                s = engine.getTransferStatus(batch, 0, st);
                if (!s.ok()) {
                    std::printf("[prefill] getTransferStatus failed: %s\n",
                                s.ToString().c_str());
                    return 1;
                }
                if (st.s == mooncake::TransferStatusEnum::FAILED) {
                    std::printf("[prefill] transfer FAILED\n");
                    return 1;
                }
                std::this_thread::sleep_for(std::chrono::microseconds(200));
            } while (st.s != mooncake::TransferStatusEnum::COMPLETED);
            double ms = std::chrono::duration<double, std::milli>(
                            std::chrono::steady_clock::now() - t0)
                            .count();
            double gbs = PAGE_BYTES / (ms * 1e-3) / 1e9;
            if (gbs > best) best = gbs;
            std::printf("[prefill] round%d: %.2f ms  %.1f GB/s\n", r, ms, gbs);
            engine.freeBatchID(batch);
        }
        std::printf("[prefill] best %.1f GB/s\n", best);
        uint64_t done = 0x5EED5EED;
        write(c2p[1], &done, sizeof(done));
        close(c2p[1]);
        return 0;
    }

    // ---------------- decode（父进程，接收方）----------------
    close(c2p[1]);
    close(p2c[0]);
    mooncake::TransferEngine engine(true, {});
    if (engine.init("P2PHANDSHAKE", "127.0.0.1:0", "127.0.0.1", 0)) {
        std::printf("[decode] engine init FAILED\n");
        return 1;
    }
    const int rpc_port = engine.getRpcPort();
    std::printf("[decode] rpc_port=%d\n", rpc_port);

    float *page = nullptr;
    HIP_CHECK(hipMalloc((void **)&page, PAGE_BYTES));
    HIP_CHECK(hipMemset(page, 0, PAGE_BYTES));
    if (engine.registerLocalMemory(page, PAGE_BYTES, "hip:0")) {
        std::printf("[decode] registerLocalMemory FAILED\n");
        return 1;
    }

    uint64_t hello = 0;
    if (read(c2p[0], &hello, sizeof(hello)) != sizeof(hello)) return 1;
    std::printf("[decode] prefill rpc_port=%d\n", (int)hello);

    uint64_t mine[2] = {static_cast<uint64_t>(rpc_port),
                        reinterpret_cast<uint64_t>(page)};
    if (write(p2c[1], mine, sizeof(mine)) != sizeof(mine)) return 1;

    uint64_t done = 0;
    if (read(c2p[0], &done, sizeof(done)) != sizeof(done)) return 1;

    std::vector<float> hpage(PAGE_BYTES / 4), hwant(PAGE_BYTES / 4);
    HIP_CHECK(hipMemcpy(hpage.data(), page, PAGE_BYTES, hipMemcpyDeviceToHost));
    fill_page(hwant.data(), hwant.size());
    size_t bad = 0;
    for (size_t i = 0; i < hwant.size(); ++i)
        if (hpage[i] != hwant[i]) ++bad;
    std::printf("[decode] bitwise: %zu/%zu mismatches -> %s\n", bad,
                hwant.size(), bad ? "FAIL" : "PASS");
    return bad ? 1 : 0;
}
