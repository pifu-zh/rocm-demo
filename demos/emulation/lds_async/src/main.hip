// SPDX-License-Identifier: Apache-2.0
// Extraction driver for the verbatim aiter module op_lds.hpp
// (csrc/kernels/mha_native/fused/op_lds.hpp @ 1eab5ae12, MIT).
//
// What is exercised: the K path — async_copy_k_subtile (DRAM->LDS via
// __builtin_amdgcn_raw_ptr_buffer_load_lds, zero VGPR) x two headdim halves,
// then async_load_fence + s_barrier, then a full LDS dump to global memory.
// The host model recomputes the K layout byte map from the module's own
// documented constants (buf_base 4608B, per-warp 0x110, per-issue 0x440,
// lane*4 fan-out) and compares BITWISE.
//
// Modes:
//   0  faithful order (fence + barrier before read)  — must be bitwise exact
//   1  NO_FENCE negative control (read without draining vmcnt) — racy; any
//      mismatch across reps proves the fence is load-bearing
//   2  wave-size report (wave64 requirement of the module on gfx1030)
#include <hip/hip_runtime.h>
#include <cstdio>
#include <cstdlib>
#include <cstring>

#include "op_lds.hpp"

#define CK(x)                                                                    \
    do {                                                                         \
        const hipError_t e_ = (x);                                               \
        if (e_ != hipSuccess) {                                                  \
            std::printf("HIP error %s at %d\n", hipGetErrorString(e_), __LINE__);\
            std::exit(1);                                                        \
        }                                                                        \
    } while (0)

namespace {
constexpr int kRows = 64;          // seqlen_k rows of the K tile
constexpr int kCols = 64;          // headdim (two 32-wide halves: k_col 0 / 32)
constexpr int kStride = 64;        // bf16 elements per source row
constexpr int kBufs = 2;           // two LDS buffers (one per half)
constexpr int kLdsBytes = kBufs * 4608;
constexpr unsigned kConfig = 0x31014000u;   // gfx1030 V# word3 (opus lesson)

__global__ void lds_async_probe(const unsigned short* __restrict__ k_src,
                                unsigned* __restrict__ out, int stride_k,
                                int mode) {
    extern __shared__ char lds[];
    const __amdgpu_buffer_rsrc_t rsrc = __builtin_amdgcn_make_buffer_rsrc(
        const_cast<unsigned short*>(k_src), 0, 0xffffffffu, kConfig);

    if (mode == 2) {
        out[blockIdx.x] = static_cast<unsigned>(warpSize);
        return;
    }

    // The two headdim halves, exactly as pipeline.hpp stages them
    // (kv_byte_base = 0 for a single tile; k_col_offset 0 / 32).
    async_copy_k_subtile(reinterpret_cast<char*>(lds), rsrc, stride_k,
                         /*kv_byte_base=*/0, /*k_col_offset=*/0, /*buf_idx=*/0);
    if (mode == 0)
        async_copy_k_subtile(reinterpret_cast<char*>(lds), rsrc, stride_k,
                             0, 32, 1);

    if (mode == 0) {
        async_load_fence(0);   // drain all outstanding copies (data in LDS)
        s_barrier();           // all waves' copies retired before any read
    }
    // mode 1: intentionally no fence — vmcnt still outstanding, LDS read races
    // the in-flight buffer_load...lds copies. barrier only (block-wide read).
    __syncthreads();

    const unsigned n_dw = kLdsBytes / 4;
    for (unsigned i = threadIdx.x; i < n_dw; i += blockDim.x)
        out[blockIdx.x * n_dw + i] = reinterpret_cast<unsigned*>(lds)[i];
}
}  // namespace

int main() {
    hipDeviceProp_t prop;
    CK(hipGetDeviceProperties(&prop, 0));
    std::printf("device: %s (%d CUs)\n", prop.name, prop.multiProcessorCount);

    // source matrix: tag every bf16 cell with a collision-free 16-bit pattern
    constexpr int n_u16 = kRows * kStride;
    unsigned short* hsrc;
    CK(hipHostMalloc(reinterpret_cast<void**>(&hsrc), n_u16 * 2));
    for (int r = 0; r < kRows; ++r)
        for (int c = 0; c < kCols; ++c)
            hsrc[r * kStride + c] =
                static_cast<unsigned short>((r * 67 + c * 3 + 1) & 0xFFFF);

    // host model of the K layout byte map (the module's documented constants)
    unsigned exp[kLdsBytes / 4] = {};
    bool mapped[kLdsBytes / 4] = {};   // K layout has 16B padding gaps per
                                       // per-warp slab — padding is never
                                       // written by the module, so compare
                                       // only mapped slots
    for (int buf = 0; buf < kBufs; ++buf)
        for (int warp = 0; warp < 4; ++warp)
            for (int issue = 0; issue < 4; ++issue)
                for (int lane = 0; lane < 64; ++lane) {
                    const int n_base = (lane >> 4) * 4 + warp;
                    const int d_in_chunk = (lane & 15) * 2;
                    const int n = n_base + issue * 16;
                    const int d = d_in_chunk + buf * 32;
                    const unsigned lo = hsrc[n * kStride + d];
                    const unsigned hi = hsrc[n * kStride + d + 1];
                    const int byte_off = buf * 4608 + warp * 0x110
                                       + issue * 0x440 + lane * 4;
                    exp[byte_off / 4] = lo | (hi << 16);
                    mapped[byte_off / 4] = true;
                }

    unsigned short* d_src; unsigned* d_out;
    CK(hipMalloc(reinterpret_cast<void**>(&d_src), n_u16 * 2));
    CK(hipMalloc(&d_out, (kLdsBytes / 4 + 64) * 4));
    CK(hipMemcpy(d_src, hsrc, n_u16 * 2, hipMemcpyHostToDevice));

    unsigned* hout;
    CK(hipHostMalloc(reinterpret_cast<void**>(&hout), (kLdsBytes / 4 + 64) * 4));

    // mode 2: wave size actually compiled into the kernel (module needs 64)
    lds_async_probe<<<1, 256, kLdsBytes>>>(d_src, d_out, kStride, 2);
    CK(hipGetLastError()); CK(hipDeviceSynchronize());
    CK(hipMemcpy(hout, d_out, 4, hipMemcpyDeviceToHost));
    std::printf("kernel wavefront size: %u (module mapping assumes 64)\n", hout[0]);
    const bool wave_ok = (hout[0] == 64);

    // mode 0: faithful order — bitwise exactness, 3 reps
    int bad_total = 0;
    for (int rep = 0; rep < 3; ++rep) {
        CK(hipMemset(d_out, 0, (kLdsBytes / 4) * 4));
        lds_async_probe<<<1, 256, kLdsBytes>>>(d_src, d_out, kStride, 0);
        CK(hipGetLastError()); CK(hipDeviceSynchronize());
        CK(hipMemcpy(hout, d_out, (kLdsBytes / 4) * 4, hipMemcpyDeviceToHost));
        int bad = 0, first = -1;
        for (unsigned i = 0; i < kLdsBytes / 4; ++i)
            if (mapped[i] && hout[i] != exp[i]) { ++bad; if (first < 0) first = static_cast<int>(i); }
        if (rep == 0 && bad)
            std::printf("  first mismatch: lds dword %u (byte %u): got %08x want %08x\n",
                        first, first * 4, hout[first], exp[first]);
        bad_total += bad;
        std::printf("faithful rep%d: %d/%u dwords mismatched -> %s\n", rep, bad,
                    kLdsBytes / 4, bad ? "FAIL" : "PASS");
    }

    // mode 1: no-fence negative control, 10 reps — any mismatch = fence proven
    int fence_hits = 0;
    for (int rep = 0; rep < 10; ++rep) {
        CK(hipMemset(d_out, 0, (kLdsBytes / 4) * 4));
        lds_async_probe<<<1, 256, kLdsBytes>>>(d_src, d_out, kStride, 1);
        CK(hipGetLastError()); CK(hipDeviceSynchronize());
        CK(hipMemcpy(hout, d_out, (kLdsBytes / 4) * 4, hipMemcpyDeviceToHost));
        for (unsigned i = 0; i < kLdsBytes / 4; ++i)
            if (mapped[i] && hout[i] != exp[i]) { ++fence_hits; break; }
    }
    std::printf("no-fence control: %d/10 reps produced stale data -> fence %s\n",
                fence_hits, fence_hits > 0 ? "LOAD-BEARING" : "not observed (racy; inconclusive)");

    std::printf("lds_async probe: %s\n",
                (wave_ok && bad_total == 0) ? "PASS" : "FAIL");
    return (wave_ok && bad_total == 0) ? 0 : 1;
}
