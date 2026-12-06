// SPDX-License-Identifier: Apache-2.0
// Extraction driver for the verbatim aiter module hip_reduce.h
// (csrc/include/hip_reduce.h @ 1eab5ae12, MIT) — the DPP wave-reduction tree
// (gfx1030 takes the non-GFX9 branches: quad_perm + row_xmask +
// warp_permlanex16).
//
// All expectations are recomputed on the host from integer-valued floats
// (exactly representable sums -> bitwise-safe), never from the module's own
// output. Negative control: the ArgMax tie-break direction is asserted to
// MATTER — a flipped expectation must disagree, else the test measures
// nothing.
#include <hip/hip_runtime.h>
#include <cstdio>
#include <cstdlib>

#include "hip_reduce.h"

#define CK(x)                                                                    \
    do {                                                                         \
        const hipError_t e_ = (x);                                               \
        if (e_ != hipSuccess) {                                                  \
            std::printf("HIP error %s at %d\n", hipGetErrorString(e_), __LINE__);\
            std::exit(1);                                                        \
        }                                                                        \
    } while (0)

namespace {
constexpr int kWave = 32;

__global__ void dpp_reduce_probe(const float* __restrict__ in,
                                 float* __restrict__ out_sum,     // [w, w16h0, w16h1, max]
                                 int* __restrict__ out_key,       // [argmax_key, argmax_tie_key]
                                 int mode) {
    const int lane = static_cast<int>(threadIdx.x);
    const float v = in[lane];

    if (mode == 0) {  // full-wave sum + max (the upstream WARP_SIZE call form)
        float s = wave_reduce<float>(v, aiter::Sum{});
        float m = wave_reduce<float>(v, aiter::Max{});
        if (lane == 0) { out_sum[0] = s; out_sum[3] = m; }
        return;
    }
    if (mode == 2) {  // multithread_reduce, the moe_fused_gate shape:
                      // 8 rows x 4 threads/row, ArgMin + ArgMax over kvp
        aiter::KeyValuePair<int, float> kv{lane, v};
        const int row = lane / 4;
        auto rmin = multithread_reduce<aiter::KeyValuePair<int, float>>(
            kv, aiter::ArgMin{}, 4);
        auto rmax = multithread_reduce<aiter::KeyValuePair<int, float>>(
            kv, aiter::ArgMax{}, 4);
        if (lane % 4 == 0) { out_key[row] = rmin.key; out_key[8 + row] = rmax.key; }
        float fmin = multithread_reduce<float>(v, aiter::Min{}, 4);
        float fmax = multithread_reduce<float>(v, aiter::Max{}, 4);
        if (lane % 4 == 0) { out_sum[row] = fmin; out_sum[8 + row] = fmax; }
        return;
    }
    if (mode == 1) {  // ArgMax over KeyValuePair; tie => lower key (upstream rule)
        aiter::KeyValuePair<int, float> kv{lane, v};   // upstream convention
        auto r = wave_reduce<aiter::KeyValuePair<int, float>>(kv, aiter::ArgMax{});
        out_key[lane] = r.key;
    }
}
}  // namespace

int main() {
    hipDeviceProp_t prop;
    CK(hipGetDeviceProperties(&prop, 0));
    std::printf("device: %s (warpSize %d)\n", prop.name, prop.warpSize);

    // integer-valued floats: every partial sum is exactly representable, so
    // bitwise comparison against the host model is sound
    float hin[kWave];
    for (int i = 0; i < kWave; ++i) hin[i] = static_cast<float>((i * 13) % 97 - 48);
    // mode 2 data: duplicate maxima at lanes 5 and 20 (tie)
    float htie[kWave];
    for (int i = 0; i < kWave; ++i) htie[i] = 1.0f + i;
    htie[5] = 1.0e6f; htie[20] = 1.0e6f;

    float* d_in; float* d_sum; int* d_key;
    CK(hipMalloc(reinterpret_cast<void**>(&d_in), kWave * 4));
    CK(hipMalloc(&d_sum, 32 * 4));
    CK(hipMalloc(&d_key, kWave * 4));
    float hsum[32]; int hkey[kWave];

    // ---- mode 0 ----
    CK(hipMemcpy(d_in, hin, kWave * 4, hipMemcpyHostToDevice));
    dpp_reduce_probe<<<1, kWave>>>(d_in, d_sum, d_key, 0);
    CK(hipGetLastError()); CK(hipDeviceSynchronize());
    CK(hipMemcpy(hsum, d_sum, 8 * 4, hipMemcpyDeviceToHost));

    long host_sum = 0;
    for (int i = 0; i < kWave; ++i) host_sum += (i * 13) % 97 - 48;
    float host_max = hin[0];
    for (int i = 1; i < kWave; ++i) host_max = host_max > hin[i] ? host_max : hin[i];

    int bad0 = 0;
    if (hsum[0] != static_cast<float>(host_sum)) { std::printf("sum: got %f want %f\n", hsum[0], static_cast<float>(host_sum)); ++bad0; }
    if (hsum[3] != host_max) { std::printf("max: got %f want %f\n", hsum[3], host_max); ++bad0; }
    std::printf("full-wave sum/max: %s\n", bad0 ? "FAIL" : "PASS");

    // ---- mode 2: multithread_reduce rows of 4 (moe_fused_gate shape) ----
    CK(hipMemcpy(d_in, hin, kWave * 4, hipMemcpyHostToDevice));
    dpp_reduce_probe<<<1, kWave>>>(d_in, d_sum, d_key, 2);
    CK(hipGetLastError()); CK(hipDeviceSynchronize());
    CK(hipMemcpy(hsum, d_sum, 16 * 4, hipMemcpyDeviceToHost));
    CK(hipMemcpy(hkey, d_key, kWave * 4, hipMemcpyDeviceToHost));
    int bad2 = 0;
    for (int r = 0; r < 8; ++r) {
        int amin = r * 4, amax = r * 4;
        for (int j = 1; j < 4; ++j) {
            const int l = r * 4 + j;
            if (hin[l] < hin[amin]) amin = l;
            if (hin[l] > hin[amax]) amax = l;
        }
        if (hkey[r] != amin || hkey[8 + r] != amax) { ++bad2;
            std::printf("  row%d: min key got %d want %d | max key got %d want %d\n",
                        r, hkey[r], amin, hkey[8 + r], amax); }
        if (hsum[r] != hin[amin] || hsum[8 + r] != hin[amax]) { ++bad2;
            std::printf("  row%d: min val got %f want %f | max val got %f want %f\n",
                        r, hsum[r], hin[amin], hsum[8 + r], hin[amax]); }
    }
    std::printf("multithread_reduce rows-of-4 (ArgMin/ArgMax/Min/Max): %s\n",
                bad2 ? "FAIL" : "PASS");

    // ---- mode 1: argmax no-tie ----
    CK(hipMemcpy(d_in, hin, kWave * 4, hipMemcpyHostToDevice));
    dpp_reduce_probe<<<1, kWave>>>(d_in, d_sum, d_key, 1);
    CK(hipGetLastError()); CK(hipDeviceSynchronize());
    CK(hipMemcpy(hkey, d_key, kWave * 4, hipMemcpyDeviceToHost));
    int want_arg = 0;
    for (int i = 1; i < kWave; ++i) if (hin[i] > hin[want_arg]) want_arg = i;
    int bad1 = 0;
    for (int i = 0; i < kWave; ++i) if (hkey[i] != want_arg) ++bad1;
    std::printf("argmax (no tie): want key %d, all-lane agree %s\n", want_arg, bad1 ? "FAIL" : "PASS");

    // ---- mode 1 on tie data: lower key must win (upstream ArgMax rule) ----
    CK(hipMemcpy(d_in, htie, kWave * 4, hipMemcpyHostToDevice));
    dpp_reduce_probe<<<1, kWave>>>(d_in, d_sum, d_key, 1);
    CK(hipGetLastError()); CK(hipDeviceSynchronize());
    CK(hipMemcpy(hkey, d_key, kWave * 4, hipMemcpyDeviceToHost));
    int tie_ok = (hkey[0] == 5);  // lower lane (5), not higher (20)
    std::printf("argmax tie (lanes 5 & 20 equal): key=%d -> %s\n", hkey[0],
                tie_ok ? "PASS (lower key wins)" : "FAIL");

    // ---- negative control: flipped tie expectation MUST disagree ----
    int flip_differs = (hkey[0] != 20);
    std::printf("negative control (flipped expectation disagrees): %s\n",
                flip_differs ? "PASS (tie direction is measured)" : "FAIL (test blind)");

    const bool ok = (bad0 == 0) && (bad1 == 0) && (bad2 == 0) && tie_ok && flip_differs;
    std::printf("dpp_reduce probe: %s\n", ok ? "PASS" : "FAIL");
    return ok ? 0 : 1;
}
