// SPDX-License-Identifier: Apache-2.0
// Extraction driver for the verbatim aiter modules mx_quant_utils.h +
// quant_amax_floor.h (@ 1eab5ae12, MIT) — E8M0 block-scale rounding for the
// MX format family.
//
// Verification is bitwise against a host model derived from the DOCUMENTED
// formulas (floor/ceil pow2, even-rounding bit add), computed in double
// (float multiply of two floats is exactly representable in double, so
// double-compute-then-cast predicts the device float multiply exactly).
// Sweep: boundary/pow2/floor/NaN/Inf values + random, x 4 modes x 3 dtypes.
// Also verifies the inv_scale() doc claim (rcp == 1.0f/dq for all 256 E8M0
// bytes except 254, where rcp flushes the 2^-127 subnormal to +0) and the
// mx_scale_shuffle_idx tile permutation (no collisions).
#include <hip/hip_runtime.h>
#include <cstdint>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <limits>

#include "mx_quant_utils.h"
#include "quant_amax_floor.h"

#define CK(x)                                                                    \
    do {                                                                         \
        const hipError_t e_ = (x);                                               \
        if (e_ != hipSuccess) {                                                  \
            std::printf("HIP error %s at %d\n", hipGetErrorString(e_), __LINE__);\
            std::exit(1);                                                        \
        }                                                                        \
    } while (0)

namespace {

constexpr int kN = 4096;   // amax test vector length

template <int M>
__device__ void emit_all(float a, unsigned& slot, unsigned char* bytes,
                         float* dqs, int i) {
    // M is the compile-time mode ladder: template args must be constexpr
    // (the module's switch-on-constant discipline, same as s_waitcnt).
    constexpr aiter::MxScaleRoundMode RM = aiter::MxScaleRoundMode(M);
    const auto emit1 = [&](auto dt_tag) {
        constexpr aiter::MxDtype DT = decltype(dt_tag)::value;
        const auto bs = aiter::fp_f32_to_e8m0_block_scale<RM, DT>(a);
        bytes[i * 12 + slot] = bs.byte;
        dqs[i * 12 + slot] = bs.dq_scale;
        ++slot;
    };
    emit1(std::integral_constant<aiter::MxDtype, aiter::MxDtype::FP4_E2M1>{});
    emit1(std::integral_constant<aiter::MxDtype, aiter::MxDtype::FP8_E4M3>{});
    emit1(std::integral_constant<aiter::MxDtype, aiter::MxDtype::FP8_E4M3_FNUZ>{});
}

__global__ void scale_probe(const float* __restrict__ amax,
                            unsigned char* __restrict__ bytes,
                            float* __restrict__ dqs, int n) {
    const int i = blockIdx.x * blockDim.x + threadIdx.x;
    if (i >= n) return;
    const float a = amax[i];
    unsigned slot = 0;
    emit_all<0>(a, slot, bytes, dqs, i);
    emit_all<1>(a, slot, bytes, dqs, i);
    emit_all<2>(a, slot, bytes, dqs, i);
    emit_all<3>(a, slot, bytes, dqs, i);
}

__global__ void rcp_probe(float* __restrict__ out) {
    // all 256 E8M0 bytes -> hardware rcp of the dequant scale
    for (int b = 0; b < 256; ++b) {
        aiter::E8m0BlockScale bs{};
        bs.byte = static_cast<unsigned char>(b);
        bs.dq_scale = __builtin_bit_cast(
            float, (static_cast<unsigned>(b) << 23));
        out[b] = bs.inv_scale();
    }
}

__global__ void shuffle_probe(int* __restrict__ out, int scaleN_pad) {
    // full 32x64 tile index map for the swizzled E8M0 scale layout
    for (int x = 0; x < 32; ++x)
        for (int y = 0; y < 64; ++y)
            out[x * 64 + y] = aiter::mx_scale_shuffle_idx(scaleN_pad, x, y);
}

// ---- host model: documented formulas, double-exact prediction of the
// float multiply (two floats multiply exactly in double; cast = the
// correctly-rounded product the device computes) ----
struct Pred { unsigned char byte; float dq; };
uint32_t bits_of(float f) { uint32_t u; __builtin_memcpy(&u, &f, 4); return u; }
float float_of(uint32_t u) { float f; __builtin_memcpy(&f, &u, 4); return f; }

Pred predict(int rmode, int max_pos_id, float amax) {
    // dtype constants, verbatim from MxDtypeConfig specializations
    const int tgt_pow2 = max_pos_id == 0 ? 2 : max_pos_id == 1 ? 8 : 7;
    const double inv_max_pos = max_pos_id == 0 ? 1.0 / 6.0
                             : max_pos_id == 1 ? 1.0 / 448.0 : 1.0 / 240.0;
    const double inv_max_pow2 = std::exp2(-double(tgt_pow2));
    const int mbits = max_pos_id == 0 ? 1 : 3;
    const uint32_t even_add = 1u << (23 - mbits - 1);

    uint32_t exp;
    if (rmode == 1) {          // RoundUp: ceil_pow2(amax * inv_max_pos)
        const uint32_t u = bits_of(float(double(amax) * inv_max_pos));
        exp = (u >> 23) & 0xFF;
        if (exp < 0xFF && (u & 0x7FFFFFu)) exp += 1;
    } else if (rmode == 0) {   // RoundDown: floor_pow2(amax * inv_max_pow2)
        const uint32_t u = bits_of(float(double(amax) * inv_max_pow2));
        exp = (u >> 23) & 0xFF;
    } else if (rmode == 3) {   // Ceil: ceil_pow2(amax * inv_max_pow2)
        const uint32_t u = bits_of(float(double(amax) * inv_max_pow2));
        exp = (u >> 23) & 0xFF;
        if (exp < 0xFF && (u & 0x7FFFFFu)) exp += 1;
    } else {                   // Even: mantissa half-step round then -target
        const uint32_t rounded = (bits_of(amax) + even_add) & 0xFF800000u;
        const uint32_t raw = (rounded >> 23) & 0xFF;
        exp = raw >= uint32_t(tgt_pow2) ? raw - uint32_t(tgt_pow2) : 0u;
    }
    // E8M0 byte = the biased EXPONENT field itself, not the float's top
    // byte (2^(byte-127) = dq_scale)
    return {static_cast<unsigned char>(exp & 0xFF), float_of(exp << 23)};
}

}  // namespace

int main() {
    hipDeviceProp_t prop;
    CK(hipGetDeviceProperties(&prop, 0));
    std::printf("device: %s (warpSize %d)\n", prop.name, prop.warpSize);

    // test vector: boundaries, pow2 x quarters, the amax floor, extremes,
    // NaN/Inf, random
    float hin[kN];
    int n = 0;
    const float specials[] = {6.0f, 448.0f, 240.0f, 4.0f, 256.0f, 128.0f,
                              1.0e-10f /*kAmaxFloor*/, 0.5f, 1.5f, 3.0f, 7.0f,
                              447.9f, 1e-30f, 1e30f};
    for (float v : specials) hin[n++] = v;
    for (int k = -20; k <= 20 && n < kN; ++k)
        for (int q = 1; q <= 4 && n < kN; ++q)
            hin[n++] = std::ldexp(float(q) * 0.25f, k);       // 2^k*[.25,.5,.75,1]
    srand(2026);
    while (n < kN - 3) {
        hin[n++] = std::ldexp(static_cast<float>(static_cast<double>(rand()) / RAND_MAX),
                              rand() % 40 - 20);
    }
    hin[n++] = 0.0f; hin[n++] = std::nanf(""); hin[n++] = std::numeric_limits<float>::infinity();

    float* d_in; unsigned char* d_bytes; float* d_dqs;
    CK(hipMalloc(reinterpret_cast<void**>(&d_in), kN * 4));
    CK(hipMalloc(reinterpret_cast<void**>(&d_bytes), size_t(kN) * 12));
    CK(hipMalloc(reinterpret_cast<void**>(&d_dqs), size_t(kN) * 12 * 4));
    CK(hipMemcpy(d_in, hin, kN * 4, hipMemcpyHostToDevice));

    scale_probe<<<(kN + 255) / 256, 256>>>(d_in, d_bytes, d_dqs, kN);
    CK(hipGetLastError()); CK(hipDeviceSynchronize());
    unsigned char* hbytes;
    float* hdq;
    CK(hipHostMalloc(reinterpret_cast<void**>(&hbytes), size_t(kN) * 12));
    CK(hipHostMalloc(reinterpret_cast<void**>(&hdq), size_t(kN) * 12 * 4));
    CK(hipMemcpy(hbytes, d_bytes, size_t(kN) * 12, hipMemcpyDeviceToHost));
    CK(hipMemcpy(hdq, d_dqs, size_t(kN) * 12 * 4, hipMemcpyDeviceToHost));

    int bad = 0, first = -1;
    const char* mode_names[4] = {"RoundDown", "RoundUp", "Even", "Ceil"};
    const char* dtype_names[3] = {"FP4_E2M1", "FP8_E4M3", "FP8_E4M3_FNUZ"};
    for (int i = 0; i < n; ++i)
        for (int m = 0; m < 4; ++m)
            for (int dt = 0; dt < 3; ++dt) {
                const unsigned slot = unsigned(m * 3 + dt);
                const Pred p = predict(m, dt, hin[i]);
                const unsigned idx = i * 12 + slot;
                const bool dq_eq = (hdq[idx] == p.dq)
                                 || (std::isnan(hdq[idx]) && std::isnan(p.dq));
                if (hbytes[idx] != p.byte || !dq_eq) {
                    ++bad;
                    if (first < 0) {
                        first = idx;
                        std::printf("  first mismatch at amax=%g %s/%s: "
                                    "byte got %02x want %02x\n",
                                    hin[i], mode_names[m], dtype_names[dt],
                                    hbytes[idx], p.byte);
                    }
                }
            }
    std::printf("e8m0 scale sweep (%d amax x 4 modes x 3 dtypes = %d cases): "
                "%d mismatched -> %s\n",
                n, n * 12, bad, bad ? "FAIL" : "PASS");

    // amax floor constant: bit pattern + documented scale-range claims
    const bool floor_bits = bits_of(aiter::kAmaxFloor) == bits_of(1e-10f);
    const double inv = 448.0 / aiter::kAmaxFloor;
    const bool floor_claim = inv > 4.4e12 && inv < 4.6e12;
    std::printf("kAmaxFloor: bits==1e-10f %s, 448/floor=%.3e (doc: ~4.5e12) %s\n",
                floor_bits ? "OK" : "BAD", inv, floor_claim ? "OK" : "BAD");

    // inv_scale(): doc claim — rcp == 1.0f/dq for all 256 bytes except 254
    float* d_rcp; float* hrcp;
    CK(hipMalloc(reinterpret_cast<void**>(&d_rcp), 256 * 4));
    CK(hipHostMalloc(reinterpret_cast<void**>(&hrcp), 256 * 4));
    rcp_probe<<<1, 1>>>(d_rcp);
    CK(hipGetLastError()); CK(hipDeviceSynchronize());
    CK(hipMemcpy(hrcp, d_rcp, 256 * 4, hipMemcpyDeviceToHost));
    int rcp_bad = 0;
    unsigned char rcp_bad_bytes[8]; int nb = 0;
    for (int b = 0; b < 256; ++b) {
        const float dq = float_of(uint32_t(b) << 23);
        if (hrcp[b] != 1.0f / dq) { ++rcp_bad; if (nb < 8) rcp_bad_bytes[nb++] = (unsigned char)b; }
    }
    std::printf("inv_scale(): %d/256 bytes differ from 1.0f/dq (bytes:",
                rcp_bad);
    for (int i = 0; i < nb; ++i) std::printf(" %u", rcp_bad_bytes[i]);
    std::printf(") -> doc claim %s\n",
                (rcp_bad == 1 && rcp_bad_bytes[0] == 254)
                    ? "CONFIRMED (only 254: 2^-127 subnormal flushed to +0)"
                    : "MISMATCH");

    // mx_scale_shuffle_idx: full-tile bijection
    int* d_map; int* hmap;
    CK(hipMalloc(reinterpret_cast<void**>(&d_map), 32 * 64 * 4));
    CK(hipHostMalloc(reinterpret_cast<void**>(&hmap), 32 * 64 * 4));
    shuffle_probe<<<1, 1>>>(d_map, 64);
    CK(hipGetLastError()); CK(hipDeviceSynchronize());
    CK(hipMemcpy(hmap, d_map, 32 * 64 * 4, hipMemcpyDeviceToHost));
    int seen[64 * 64] = {}; int collide = 0;
    for (int i = 0; i < 32 * 64; ++i) {
        if (hmap[i] < 0 || hmap[i] >= 64 * 64 || seen[hmap[i]]) { ++collide; }
        seen[hmap[i]] = 1;
    }
    std::printf("mx_scale_shuffle_idx tile map (32x64, pad 64): %s\n",
                collide ? "NOT A PERMUTATION" : "bijection OK");

    const bool ok = (bad == 0) && floor_bits && floor_claim
                 && (rcp_bad == 1 && rcp_bad_bytes[0] == 254) && collide == 0;
    std::printf("mx_scale_round probe: %s\n", ok ? "PASS" : "FAIL");
    return ok ? 0 : 1;
}
