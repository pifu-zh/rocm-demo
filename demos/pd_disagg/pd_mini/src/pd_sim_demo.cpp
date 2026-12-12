// SPDX-License-Identifier: Apache-2.0
// pd_sim_demo.cpp — pd_mini 库的双进程端到端 demo（Lib-1 验收）
//
// 与 mooncake_transfer_engine/pd_sim.cpp 等价行为（同一验证标准）：
//   fork 先于一切 HIP/pdm 调用；父 = decode（收方），子 = prefill（发方）；
//   双管道交换 {rpc_port, 页地址}；prefill 经 pdm::Channel::push 推 32MB KV 页
//   → decode 位级对拍；再反向 pull 验证 READ 方向。
// 本 demo 的意义：pd_sim 的调用序列被抽象成 pdm::Channel 库面——库做对了，
// 等价 demo 必须同结果。
#include <hip/hip_runtime.h>

#include <chrono>
#include <cstdio>
#include <cstring>
#include <thread>
#include <vector>

#include "pd_mini.h"

#define HIP_CHECK(x, msg) do { hipError_t e_=(x); if(e_!=hipSuccess){ \
  printf("HIP ERROR %s @%d (%s)\n", hipGetErrorString(e_), __LINE__, msg); return 2;} } while(0)

namespace {
constexpr size_t PAGE_BYTES = 32ull << 20;
constexpr uint32_t SEED = 20261212;
uint32_t pat(size_t i) {
    uint32_t x = static_cast<uint32_t>(i) * 2654435761u ^ SEED;
    return (x >> 7) | (x << 25);
}
void fill(float *host, size_t n) {
    for (size_t i = 0; i < n; ++i)
        host[i] = static_cast<float>(pat(i) & 0xFFFFFF) / 16777216.0f;
}
}  // namespace

int main(int argc, char **argv) {
    int c2p[2], p2c[2];
    if (pipe(c2p) || pipe(p2c)) { std::perror("pipe"); return 1; }

    // fork 先于一切 HIP/pdm 调用
    pid_t pid = fork();
    if (pid < 0) { std::perror("fork"); return 1; }

    if (pid == 0) {
        // ---------------- prefill（子，发送方）----------------
        close(c2p[0]); close(p2c[1]);
        pdm::Instance inst(pdm::Role::Prefill);
        std::printf("[prefill] rpc_port=%u\n", inst.rpc_port());
        float *page = nullptr;
        HIP_CHECK(hipMalloc((void **)&page, PAGE_BYTES), "prefill page");
        std::vector<float> hpage(PAGE_BYTES / 4);
        fill(hpage.data(), hpage.size());
        HIP_CHECK(hipMemcpy(page, hpage.data(), PAGE_BYTES, hipMemcpyHostToDevice), "H2D");
        if (!inst.expose(page, PAGE_BYTES, "hip:0")) return 1;

        uint64_t hello = inst.rpc_port();
        write(c2p[1], &hello, sizeof(hello));
        uint64_t msg[2];
        if (read(p2c[0], msg, sizeof(msg)) != sizeof(msg)) return 1;
        const std::string decode_seg =
            "127.0.0.1:" + std::to_string(static_cast<int>(msg[0]));
        if (!inst.connect(decode_seg)) { printf("[prefill] connect FAIL\n"); return 1; }

        double best = 0;
        for (int r = 0; r < 3; ++r) {
            auto t0 = std::chrono::steady_clock::now();
            bool ok = inst.push(page, msg[1], PAGE_BYTES);  // WRITE: 本页→decode 页
            auto t1 = std::chrono::steady_clock::now();
            if (!ok) { printf("[prefill] push FAIL\n"); return 1; }
            double ms = std::chrono::duration<double, std::milli>(t1 - t0).count();
            double gbs = PAGE_BYTES / (ms * 1e-3) / 1e9;
            if (gbs > best) best = gbs;
            std::printf("[prefill] push round%d: %.2f ms  %.1f GB/s\n", r, ms, gbs);
        }
        std::printf("[prefill] best %.1f GB/s\n", best);

        // READ 方向：把 decode 页内容拉回 prefill 侧第二页
        float *page2 = nullptr;
        HIP_CHECK(hipMalloc((void **)&page2, PAGE_BYTES), "prefill page2");
        HIP_CHECK(hipMemset(page2, 0, PAGE_BYTES), "page2 clear");
        if (!inst.pull(msg[1], page2, PAGE_BYTES)) {
            printf("[prefill] pull FAIL\n"); return 1;
        }
        std::vector<float> hback(PAGE_BYTES / 4);
        HIP_CHECK(hipMemcpy(hback.data(), page2, PAGE_BYTES, hipMemcpyDeviceToHost), "D2H");
        size_t mism = 0;
        for (size_t i = 0; i < hback.size(); ++i)
            if (hback[i] != hpage[i]) ++mism;
        std::printf("[prefill] pull bitwise: %zu/%zu mismatches -> %s\n",
                    mism, hback.size(), mism ? "FAIL" : "PASS");

        uint64_t done = 0x5EED;
        write(c2p[1], &done, sizeof(done));
        close(c2p[1]);
        return (mism == 0) ? 0 : 1;
    }

    // ---------------- decode（父，接收方）----------------
    close(c2p[1]); close(p2c[0]);
    pdm::Instance inst(pdm::Role::Decode);
    std::printf("[decode] rpc_port=%u\n", inst.rpc_port());
    float *page = nullptr;
    HIP_CHECK(hipMalloc((void **)&page, PAGE_BYTES), "decode page");
    HIP_CHECK(hipMemset(page, 0, PAGE_BYTES), "decode clear");
    if (!inst.expose(page, PAGE_BYTES, "hip:0")) return 1;

    uint64_t hello = 0;
    if (read(c2p[0], &hello, sizeof(hello)) != sizeof(hello)) return 1;
    uint64_t mine[2] = {static_cast<uint64_t>(inst.rpc_port()),
                        reinterpret_cast<uint64_t>(page)};
    write(p2c[1], mine, sizeof(mine));

    uint64_t done = 0;
    if (read(c2p[0], &done, sizeof(done)) != sizeof(done)) return 1;

    std::vector<float> hpage(PAGE_BYTES / 4), hwant(PAGE_BYTES / 4);
    HIP_CHECK(hipMemcpy(hpage.data(), page, PAGE_BYTES, hipMemcpyDeviceToHost), "D2H");
    fill(hwant.data(), hwant.size());
    size_t bad = 0;
    for (size_t i = 0; i < hwant.size(); ++i)
        if (hpage[i] != hwant[i]) ++bad;
    std::printf("[decode] push bitwise: %zu/%zu mismatches -> %s\n",
                bad, hwant.size(), bad ? "FAIL" : "PASS");
    return bad ? 1 : 0;
}
