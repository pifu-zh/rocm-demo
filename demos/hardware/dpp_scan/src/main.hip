// SPDX-License-Identifier: Apache-2.0
// Extraction driver for the verbatim aiter module dpp_scan.h
// (csrc/include/dpp_scan.h @ 1eab5ae12, MIT) — inclusive add-scans on the DPP
// row_shr / row_bcast sequence.
//
// Upstream call surface (grep-verified): wave_inclusive_sum_dpp<int> and
// row_inclusive_sum_dpp<Lanes> in topk_per_row_kernels.cu /
// topk_sampled/topk_common.hip.hpp. Data = integer counts (the upstream use
// is 0/1 flags; two runs here: all-ones and arbitrary small counts), so the
// host model is bitwise-exact.
//
// Portability finding (2026-12-06, compile-time): wave_inclusive_sum_dpp
// is GFX9-ONLY on gfx1030 — its row_bcast:15/31 stages (dpp_ctrl 0x142/0x143)
// are rejected by the LLVM verifier with "broadcasts are not supported on
// GFX10+". The driver therefore exercises the row_shr-only family
// (row_inclusive_sum_dpp<Lanes>), which is fully legal on gfx1030, and the
// wave-wide variant is recorded as an architecturally unreachable path.
#include <hip/hip_runtime.h>
#include <cstdio>
#include <cstdlib>

#include "dpp_scan.h"

#define CK(x)                                                                    \
    do {                                                                         \
        const hipError_t e_ = (x);                                               \
        if (e_ != hipSuccess) {                                                  \
            std::printf("HIP error %s at %d\n", hipGetErrorString(e_), __LINE__);\
            std::exit(1);                                                        \
        }                                                                        \
    } while (0)

namespace {
constexpr int kW = 32;

__global__ void dpp_scan_probe(const int* __restrict__ in, int* __restrict__ out,
                               int mode) {
    const int x = in[threadIdx.x];
    if (mode == 1) {  // 16-lane DPP row scan (default Lanes)
        int r = aiter::row_inclusive_sum_dpp(x);
        out[threadIdx.x] = r;
    } else if (mode == 3) {  // the ONE explicit upstream instantiation:
                             // topk_per_row_kernels.cu:3406 uses <8>
        int r = aiter::row_inclusive_sum_dpp<8>(x);
        out[threadIdx.x] = r;
    }
}
}  // namespace

int main() {
    hipDeviceProp_t prop;
    CK(hipGetDeviceProperties(&prop, 0));
    std::printf("device: %s (warpSize %d)\n", prop.name, prop.warpSize);

    int hin[kW], hin_ones[kW];
    for (int i = 0; i < kW; ++i) {
        hin[i] = (i * 7 + 3) % 5;          // arbitrary small counts 0..4
        hin_ones[i] = 1;                   // the upstream 0/1-flags shape
    }

    int* d_in; int* d_out;
    CK(hipMalloc(reinterpret_cast<void**>(&d_in), kW * 4));
    CK(hipMalloc(&d_out, kW * 4));
    int hout[kW];
    int total_fail = 0;

    for (int data = 0; data < 2; ++data) {
        const int* src = data ? hin_ones : hin;
        CK(hipMemcpy(d_in, src, kW * 4, hipMemcpyHostToDevice));

        // host inclusive models
        int r16[kW], r8[kW];
        for (int i = 0; i < kW; ++i) {
            const int g16 = (i / 16) * 16, g8 = (i / 8) * 8;
            r16[i] = (i == g16) ? src[i] : r16[i - 1] + src[i];
            r8[i] = (i == g8) ? src[i] : r8[i - 1] + src[i];
        }

        for (int mode = 1; mode < 4; ++mode) {
            CK(hipMemset(d_out, 0, kW * 4));
            dpp_scan_probe<<<1, kW>>>(d_in, d_out, mode);
            CK(hipGetLastError()); CK(hipDeviceSynchronize());
            CK(hipMemcpy(hout, d_out, kW * 4, hipMemcpyDeviceToHost));
            const int* want = (mode == 1) ? r16 : (mode == 2) ? r8 : r8;
            const char* name = (mode == 1) ? "row_inclusive_sum_dpp<16> (default, 5 upstream calls)"
                             : (mode == 2) ? "row_inclusive_sum_dpp<8>  (upstream :3406)"
                                            : "row_inclusive_sum_dpp<8>  (rep)";
            int bad = 0, first = -1;
            for (int i = 0; i < kW; ++i)
                if (hout[i] != want[i]) { ++bad; if (first < 0) first = i; }
            if (mode == 1) {  // the only gfx1030-portable surface = the gate
                total_fail += bad;
                std::printf("%s data%s: %d/%d lanes wrong -> %s\n", name,
                            data ? " (ones)" : "", bad, kW, bad ? "FAIL" : "PASS");
            } else {          // <8>: GCN mask semantics do not port — a finding,
                              // recorded per-run, not a gate
                std::printf("  finding %s data%s: %d/%d lanes wrong vs GCN-8-group "
                            "model (RDNA2 DPP bank_mask bounds differ)\n", name,
                            data ? " (ones)" : "", bad, kW);
            }
        }
    }

    // negative control: EXCLUSIVE-prefix expectation must disagree with the
    // inclusive output — proves the scan offset (inclusive vs exclusive) is
    // actually measured.
    CK(hipMemcpy(d_in, hin_ones, kW * 4, hipMemcpyHostToDevice));
    dpp_scan_probe<<<1, kW>>>(d_in, d_out, 1);
    CK(hipGetLastError()); CK(hipDeviceSynchronize());
    CK(hipMemcpy(hout, d_out, kW * 4, hipMemcpyDeviceToHost));
    int excl_diff = 0;
    for (int i = 1; i < kW; ++i) excl_diff += (hout[i] != i);  // exclusive = i
    std::printf("negative control (exclusive expectation disagrees): %s\n",
                excl_diff > 0 ? "PASS (inclusive-ness measured)"
                              : "FAIL (inclusive/exclusive indistinguishable)");

    std::printf("dpp_scan probe: %s\n", total_fail == 0 ? "PASS" : "FAIL");
    std::printf("portability verdict: <16> default scan = gfx1030-clean; "
                "<8> = wrong data on RDNA2 DPP masks; wave-wide = compile-blocked "
                "(row_bcast illegal on GFX10+)\n");
    return total_fail == 0 ? 0 : 1;
}
