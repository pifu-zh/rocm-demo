// SPDX-License-Identifier: Apache-2.0
// Extraction driver for the verbatim aiter modules warp_sort.h + opus/opus.hpp
// (csrc/include/{warp_sort.h, opus/opus.hpp, opus/dtypes.hpp} @ 1eab5ae12, MIT).
//
// Upstream call surface exercised (all callers live in
// topk_softmax_kernels_group.cu — grep-verified, nothing invented):
//   warp_bitonic_merge_sort_to_reg<float>(v, number<WARP_SIZE>{})   — line 942
//   warp_cumsum(thread_data, number<WARP_SIZE>{})                   — line 946
// Wave64 build_with_early_stop ladder (lines 1378-1439) is documented in
// README as next-deepening, not exercised here.
//
// Expectations from the host model on DISTINCT integer-valued floats
// (bijective mapping lane->value, so the descending permutation is bitwise
// well-defined; prefix sums exactly representable). Negative control: the
// ascending expectation must DISAGREE with the descending output — sort
// direction is measured, not assumed.
#include <hip/hip_runtime.h>
#include <cstdio>
#include <cstdlib>

#include "warp_sort.h"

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

__global__ void warp_sort_probe(const float* __restrict__ in,
                                float* __restrict__ out, int mode) {
    const float v = in[threadIdx.x];
    if (mode == 0) {  // wave-wide descending sort; lane i holds i-th largest
        float o = aiter::warp_bitonic_merge_sort_to_reg<float>(v, opus::number<32>{});
        out[threadIdx.x] = o;
    } else if (mode == 1) {  // inclusive prefix sum
        float c = v;
        aiter::warp_cumsum(c, opus::number<32>{});
        out[threadIdx.x] = c;
    }
}
}  // namespace

int main() {
    hipDeviceProp_t prop;
    CK(hipGetDeviceProperties(&prop, 0));
    std::printf("device: %s (warpSize %d)\n", prop.name, prop.warpSize);

    // 37 coprime 211 -> distinct values, exactly representable floats
    float hin[kW];
    for (int i = 0; i < kW; ++i) hin[i] = static_cast<float>((i * 37) % 211);

    float* d_in; float* d_out;
    CK(hipMalloc(reinterpret_cast<void**>(&d_in), kW * 4));
    CK(hipMalloc(&d_out, kW * 4));
    CK(hipMemcpy(d_in, hin, kW * 4, hipMemcpyHostToDevice));
    float hout[kW];

    // host model: descending sort + inclusive prefix sums
    float desc[kW], pref[kW];
    for (int i = 0; i < kW; ++i) desc[i] = hin[i];
    for (int i = 0; i < kW; ++i)
        for (int j = i + 1; j < kW; ++j)
            if (desc[j] > desc[i]) { float t = desc[i]; desc[i] = desc[j]; desc[j] = t; }
    float acc = 0.f;
    for (int i = 0; i < kW; ++i) { acc += hin[i]; pref[i] = acc; }
    float asc[kW];
    for (int i = 0; i < kW; ++i) asc[i] = desc[kW - 1 - i];

    // mode 0: descending sort
    CK(hipMemset(d_out, 0, kW * 4));
    warp_sort_probe<<<1, kW>>>(d_in, d_out, 0);
    CK(hipGetLastError()); CK(hipDeviceSynchronize());
    CK(hipMemcpy(hout, d_out, kW * 4, hipMemcpyDeviceToHost));
    int bad_desc = 0, first = -1;
    for (int i = 0; i < kW; ++i)
        if (hout[i] != desc[i]) { ++bad_desc; if (first < 0) first = i; }
    if (bad_desc)
        std::printf("  first mismatch lane %d: got %f want %f\n", first,
                    hout[first], desc[first]);
    std::printf("bitonic sort (descending, wave-wide): %d/%d lanes wrong -> %s\n",
                bad_desc, kW, bad_desc ? "FAIL" : "PASS");

    // negative control: ascending expectation MUST disagree with the
    // descending output — proves sort direction is measured
    int asc_diff = 0;
    for (int i = 0; i < kW; ++i) asc_diff += (hout[i] != asc[i]);
    std::printf("negative control (ascending expectation disagrees): %s\n",
                asc_diff > 0 ? "PASS (direction measured)"
                             : "FAIL (sort direction unmeasured)");

    // mode 1: inclusive prefix sum
    CK(hipMemset(d_out, 0, kW * 4));
    warp_sort_probe<<<1, kW>>>(d_in, d_out, 1);
    CK(hipGetLastError()); CK(hipDeviceSynchronize());
    CK(hipMemcpy(hout, d_out, kW * 4, hipMemcpyDeviceToHost));
    int bad_cs = 0; first = -1;
    for (int i = 0; i < kW; ++i)
        if (hout[i] != pref[i]) { ++bad_cs; if (first < 0) first = i; }
    if (bad_cs)
        std::printf("  first mismatch lane %d: got %f want %f\n", first,
                    hout[first], pref[first]);
    std::printf("warp_cumsum (inclusive): %d/%d lanes wrong -> %s\n",
                bad_cs, kW, bad_cs ? "FAIL" : "PASS");

    const bool ok = (bad_desc == 0) && (asc_diff > 0) && (bad_cs == 0);
    std::printf("warp_sort probe: %s\n", ok ? "PASS" : "FAIL");
    return ok ? 0 : 1;
}
