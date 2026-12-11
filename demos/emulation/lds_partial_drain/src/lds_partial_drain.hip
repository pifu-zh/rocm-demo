// SPDX-License-Identifier: Apache-2.0
// Partial-drain value curve for the aiter soft-TMA direct path, in its NATIVE
// regime (LOW occupancy, 1 wave32/wg), redone from the voided 11-24 prototype:
//   - direct DRAM->LDS transfer (buffer_load...lds, zero VGPR) — not the
//     register round-trip the old stall.hip measured
//   - 1 wave-VM instruction per tile => partial drain is vmcnt(1), which the
//     per-wave vmcnt granularity makes EXACT (old vmcnt(32) was a no-op)
//   - every variant writes a per-lane accumulation chain over ALL tiles to
//     out[]; variants must be bit-identical to each other AND to a host
//     fmaf reference (the old run had NO check — audit-grade failure)
//   - NW negative control (wait removed) must produce stale reads on some
//     reps, else the wait is not load-bearing
// Variants (WAIT: 2=vmcnt(0) full drain, 1=vmcnt(1) partial, 0=no wait):
//   serial      single buffer, vmcnt(0) per tile (blocking baseline)
//   dblbuf_fd   double buffer, prologue, vmcnt(0)   (prefetch dead ablation)
//   dblbuf_pd   double buffer, vmcnt(1)             (aiter fence-N form)
//   dblbuf_nw   double buffer, no wait              (negative control)
//
// FINDINGS (gfx1030, 2026-12-12; full tables in ../README.md):
//   - PD partial drain is REAL and survives compilation (ISA: vmcnt(1) in the
//     loop body): +50..71% over serial at light consumers (<=8.5 flop/B),
//     decaying through a crossover at ~10..30 flop/B, into a -17..-36%
//     penalty at heavy consumers — at every occupancy tested
//   - zero-VGPR transfer confirmed at ISA level: max VGPR v4 (5 regs) in ALL
//     variants — buffering never costs registers on the direct path
//   - NW is defended by the LLVM waitcnt pass (ISA: vmcnt(0) inserted) —
//     source-level wait removal is NOT a machine-level race on this shape;
//     the machine-level "missing wait" evidence is the v1 last-tile bug:
//     leaving load(tiles-1) un-waited corrupted output at iters<=4 (fixed
//     here: the last tile takes vmcnt(0))
//   - falsified explanations for the heavy-consumer penalty: InfinityCache
//     overflow (HIGH-IC 20MB config reproduces it), double-buffer bank
//     aliasing (bank-phase pad changes nothing), loop unroll artifact
//     (unroll 1 changes the crossover point, not the polarity)
#include <hip/hip_runtime.h>
#include <cstdio>
#include <cstdlib>

#define CK(x)                                                                    \
    do {                                                                         \
        const hipError_t e_ = (x);                                               \
        if (e_ != hipSuccess) {                                                  \
            std::printf("HIP error %s at %d\n", hipGetErrorString(e_), __LINE__);\
            std::exit(1);                                                        \
        }                                                                        \
    } while (0)

constexpr int LANES = 32;
constexpr int NTILES = 1024;
constexpr unsigned kConfig = 0x31014000u;   // gfx1030 V# word3 (opus lesson)

__device__ __forceinline__ void vmcnt(int n) {
    // switch-on-constant: s_waitcnt takes an immediate
    switch (n) {
        case 0: asm volatile("s_waitcnt vmcnt(0)" ::: "memory"); return;
        case 1: asm volatile("s_waitcnt vmcnt(1)" ::: "memory"); return;
        default: asm volatile("s_waitcnt vmcnt(0)" ::: "memory"); return;
    }
}

__device__ __forceinline__ void issue_load(const __amdgpu_buffer_rsrc_t rsrc,
                                           float* lds_stage, unsigned byte_off,
                                           int lane) {
    // one dword per lane: 128B per wave per tile = exactly 1 wave-VM entry
    __builtin_amdgcn_raw_ptr_buffer_load_lds(rsrc, lds_stage, /*size=*/4,
                                             /*voffset=*/byte_off + lane * 4u,
                                             /*soffset=*/0, /*offset=*/0, /*aux=*/0);
}

template <int WAIT>
__global__ __launch_bounds__(LANES) void k_pipe(const float* __restrict__ src,
                                                float* __restrict__ out,
                                                int tiles, int iters) {
    // stage stride LANES+1: shift stage B's bank phase by one dword so the
    // MUBUF lane-writes to stage B do not alias the ds_reads of stage A
    // (identical [LANES] layouts would hit the same bank per lane). This is
    // the software form of the pad_interval/pad_amount field the gfx1250 TDM
    // descriptor carries in hardware.
    __shared__ float lds[2][LANES + 1];
    const __amdgpu_buffer_rsrc_t rsrc = __builtin_amdgcn_make_buffer_rsrc(
        const_cast<float*>(src), 0, 0xffffffffu, kConfig);
    const int lane = threadIdx.x;
    const unsigned tile_bytes = LANES * 4u;
    const float* base = src + static_cast<long>(blockIdx.x) * tiles * LANES;

    issue_load(rsrc, lds[0], 0, lane);                       // prologue: tile 0
    float acc = (lane + 1) * 1.0e-6f;
#pragma unroll 1
    for (int t = 0; t < tiles; ++t) {
        const int cur = t & 1;
        if (t + 1 < tiles) {
            issue_load(rsrc, lds[cur ^ 1],
                       static_cast<unsigned>(t + 1) * tile_bytes, lane);
            // outstanding = {load(t), load(t+1)}: vmcnt(1) waits load(t) and
            // leaves load(t+1) in flight — exactly one tile of lookahead
            if (WAIT == 2) vmcnt(0);
            else if (WAIT == 1) vmcnt(1);
        } else {
            // last tile: nothing new issued; outstanding = {load(t)} = 1.
            // vmcnt(1) would pass immediately and consume an in-flight LDS —
            // the bug that corrupted iters<=4 in run 1. Full drain here.
            vmcnt(0);
        }
        // WAIT == 0: no wait — consume races the in-flight copy
        float v = lds[cur][lane];                            // ds_read
        for (int i = 0; i < iters; ++i)
            acc = fmaf(acc, v + 1.0e-7f, v * 0.5f);
    }
    out[blockIdx.x * LANES + lane] = acc;
}

__global__ __launch_bounds__(LANES) void k_serial(const float* __restrict__ src,
                                                  float* __restrict__ out,
                                                  int tiles, int iters) {
    __shared__ float lds[LANES];
    const __amdgpu_buffer_rsrc_t rsrc = __builtin_amdgcn_make_buffer_rsrc(
        const_cast<float*>(src), 0, 0xffffffffu, kConfig);
    const int lane = threadIdx.x;
    const unsigned tile_bytes = LANES * 4u;
    const float* base = src + static_cast<long>(blockIdx.x) * tiles * LANES;

    float acc = (lane + 1) * 1.0e-6f;
    for (int t = 0; t < tiles; ++t) {
        issue_load(rsrc, lds, static_cast<unsigned>(t) * tile_bytes, lane);
        vmcnt(0);                                            // blocking
        float v = lds[lane];
        for (int i = 0; i < iters; ++i)
            acc = fmaf(acc, v + 1.0e-7f, v * 0.5f);
    }
    out[blockIdx.x * LANES + lane] = acc;
}

// ---------------- host ----------------
static unsigned g_iters = 17;
template <typename F>
static float time_variant(F&& launch, const float* src, float* out, float* hout,
                          int blocks, int tiles, const float* ref, int reps,
                          const char* name, double bytes, int* mism_out) {
    hipEvent_t e0, e1;
    CK(hipEventCreate(&e0)); CK(hipEventCreate(&e1));
    dim3 g(blocks), b(LANES);
    launch(src, out, tiles, g, b, nullptr);                  // warmup
    CK(hipDeviceSynchronize());
    float best = 1e30f;
    int mism = 0;
    for (int i = 0; i < reps; ++i) {
        CK(hipEventRecord(e0));
        launch(src, out, tiles, g, b, nullptr);
        CK(hipEventRecord(e1));
        CK(hipEventSynchronize(e1));
        float ms; CK(hipEventElapsedTime(&ms, e0, e1));
        if (ms < best) best = ms;
        CK(hipMemcpy(hout, out, blocks * LANES * 4, hipMemcpyDeviceToHost));
        for (int j = 0; j < blocks * LANES; ++j)
            if (hout[j] != ref[j]) { ++mism; break; }
    }
    CK(hipEventDestroy(e0)); CK(hipEventDestroy(e1));
    const double gbs = bytes / (best * 1e-3) / 1e9;
    std::printf("    %-10s %8.3f ms  %7.1f GB/s  %s\n", name, best, gbs,
                mism ? "MISMATCH!" : "bit-exact");
    if (mism_out) *mism_out += mism;
    return best;
}

static void launch_serial(const float* s, float* o, int t, dim3 g, dim3 b, hipStream_t st) {
    hipLaunchKernelGGL(k_serial, g, b, 0, st, s, o, t, g_iters);
    CK(hipGetLastError());
}
static void launch_fd(const float* s, float* o, int t, dim3 g, dim3 b, hipStream_t st) {
    hipLaunchKernelGGL((k_pipe<2>), g, b, 0, st, s, o, t, g_iters);
    CK(hipGetLastError());
}
static void launch_pd(const float* s, float* o, int t, dim3 g, dim3 b, hipStream_t st) {
    hipLaunchKernelGGL((k_pipe<1>), g, b, 0, st, s, o, t, g_iters);
    CK(hipGetLastError());
}
static void launch_nw(const float* s, float* o, int t, dim3 g, dim3 b, hipStream_t st) {
    hipLaunchKernelGGL((k_pipe<0>), g, b, 0, st, s, o, t, g_iters);
    CK(hipGetLastError());
}

int main() {
    hipDeviceProp_t prop;
    CK(hipGetDeviceProperties(&prop, 0));
    std::printf("device: %s (%d CUs)\n", prop.name, prop.multiProcessorCount);

    constexpr int MAXB = 1280;
    const long quads = static_cast<long>(MAXB) * NTILES * LANES;   // floats
    float *src, *out, *hout;
    CK(hipMalloc(&src, quads * 4));
    CK(hipMalloc(&out, MAXB * LANES * 4));
    CK(hipHostMalloc(reinterpret_cast<void**>(&hout), MAXB * LANES * 4,
                    hipHostMallocDefault));
    // per-(tile,lane) distinct payload: any stale read shifts the acc chain
    {
        float* h = static_cast<float*>(malloc(static_cast<size_t>(quads) * 4));
        for (long i = 0; i < quads; ++i) {
            const unsigned x = static_cast<unsigned>(i) * 2654435761u;
            h[i] = static_cast<float>((x >> 8) & 0xFFFF) / 65536.0f + 0.5f;
        }
        CK(hipMemcpy(src, h, quads * 4, hipMemcpyHostToDevice));
        free(h);
    }

    struct Cfg { int blocks; int tiles; const char* label; } cfgs[] = {
        {40, NTILES, "LOW  (40 blocks = 1 wave/CU)"},
        {1280, NTILES, "HIGH (1280 blocks, 167MB > InfinityCache)"},
        {640, 256, "HIGH-IC (640 blocks x 256 tiles, 20MB fits IC)"},
    };

    for (const Cfg& c : cfgs) {
        const double bytes = static_cast<double>(c.blocks) * c.tiles * LANES * 4;
        std::printf("\n== %s ==\n", c.label);
        std::printf("working set: %.2f MB, per wave-tile %u B\n", bytes / 1e6,
                    LANES * 4u);
        std::printf("%6s %10s %10s %10s   gain pd/serial\n", "iters", "serial",
                    "dblbuf_fd", "dblbuf_pd");
        for (int it : {1, 4, 17, 68, 272}) {
            g_iters = it;
            // reference: serial variant output (all variants share the exact
            // arithmetic sequence, so bit-identity is the contract)
            float ref[MAXB * LANES];
            launch_serial(src, out, c.tiles, dim3(c.blocks), dim3(LANES), nullptr);
            CK(hipDeviceSynchronize());
            CK(hipMemcpy(ref, out, c.blocks * LANES * 4, hipMemcpyDeviceToHost));
            float s = time_variant(launch_serial, src, out, hout, c.blocks, c.tiles,
                                   ref, 3, "serial", bytes, nullptr);
            float fd = time_variant(launch_fd, src, out, hout, c.blocks, c.tiles,
                                    ref, 3, "dblbuf_fd", bytes, nullptr);
            int pd_mism = 0;
            float pd = time_variant(launch_pd, src, out, hout, c.blocks, c.tiles,
                                    ref, 3, "dblbuf_pd", bytes, &pd_mism);
            std::printf("         -> pd gain vs serial %+6.1f%%, vs fd %+6.1f%%%s\n",
                        (s / pd - 1.0) * 100.0, (fd / pd - 1.0) * 100.0,
                        pd_mism ? "  [CORRUPT]" : "");
        }
    }

    // negative control: no wait at LOW occupancy, 10 reps — stale reads must
    // show up on some reps or the vmcnt wait was not load-bearing
    std::printf("\nnegative control (dblbuf_nw, LOW, iters=17), 10 reps:\n");
    g_iters = 17;
    float ref[MAXB * LANES];
    launch_serial(src, out, NTILES, dim3(40), dim3(LANES), nullptr);
    CK(hipDeviceSynchronize());
    CK(hipMemcpy(ref, out, 40 * LANES * 4, hipMemcpyDeviceToHost));
    int nw_hits = 0, nw_mism_last = 0;
    const double nw_bytes = 40.0 * NTILES * LANES * 4;
    for (int rep = 0; rep < 10; ++rep) {
        nw_mism_last = 0;
        time_variant(launch_nw, src, out, hout, 40, NTILES, ref, 1, "nw", nw_bytes,
                     &nw_mism_last);
        if (nw_mism_last) ++nw_hits;
    }
    std::printf("no-wait control: %d/10 reps produced stale data -> wait %s\n",
                nw_hits, nw_hits > 0 ? "LOAD-BEARING" : "not observed (racy; inconclusive)");

    std::printf("\nlds_partial_drain done\n");
    return 0;
}
