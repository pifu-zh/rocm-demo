// SPDX-License-Identifier: Apache-2.0
// Extraction driver for the verbatim aiter module topk_fp32_key.h
// (csrc/include/topk_fp32_key.h @ 1eab5ae12, MIT) — the fp32 <-> uint32
// monotone key mappings under both the radix and sampled top-k selectors.
//
// Host-only (the module is all __host__ constexpr; the header's hip_runtime
// include just needs the HIP toolchain present). The module carries its own
// compile-time verification (static_assert(keys_agree()) over boundary and
// NaN vectors) — passing compilation already proves those; this driver adds
// runtime sweeps on a systematic bit lattice, a cross-check against the
// M6 radix_topk_select rewrite's independently-written twiddle, and a
// negative control proving the key direction is measured.
#include <hip/hip_runtime.h>

#include <cstdint>
#include <cstdio>
#include <cstring>
#include <algorithm>
#include <vector>

#include "topk_fp32_key.h"

namespace {
uint32_t bits_of(float f) { uint32_t u; std::memcpy(&u, &f, 4); return u; }
float float_of(uint32_t u) { float f; std::memcpy(&f, &u, 4); return f; }
bool is_nan_bits(uint32_t u) {
    return (u & 0x7f800000u) == 0x7f800000u && (u & 0x7fffffu);
}

// M6 radix_topk_select demo's independently-written twiddle (float-in form),
// pasted from demos/algorithm/radix_topk_select/src/radix_topk_select.cpp —
// the cross-check anchor: two artifacts authored at different times must
// agree over the whole lattice.
template <bool NanHigh = false>
std::uint32_t m6_radix_key_bits(float f) {
    std::uint32_t u;
    std::memcpy(&u, &f, 4);
    if constexpr (NanHigh) {
        const std::uint32_t magnitude = u & 0x7fffffffu;
        u = magnitude > 0x7f800000u ? magnitude : u;
    }
    const std::uint32_t mask = (u >> 31) ? 0u : 0x7fffffffu;
    return u ^ mask;
}

// systematic lattice: all 256 exponents x 5 mantissas x 2 signs, plus extra
// NaN payloads and the module's own boundary/NaN vectors
struct Lattice {
    std::uint32_t v[3000];
    int n = 0;
    void add(std::uint32_t u) {
        for (int i = 0; i < n; ++i)
            if (v[i] == u) return;
        v[n++] = u;
    }
};

Lattice make_lattice() {
    Lattice L;
    for (unsigned e = 0; e < 256; ++e)
        for (std::uint32_t m : {0x00000000u, 0x00000001u, 0x00400000u,
                                0x007fffffu, 0x002aaaaau}) {
            L.add((e << 23) | m);            // positive half
            L.add(0x80000000u | (e << 23) | m);  // negative half
        }
    for (std::uint32_t p : {0x00400000u, 0x00000001u, 0x007fffffu,
                            0x003fffffu}) {
        L.add(0x7f800000u | p);              // +NaN payloads
        L.add(0xff800000u | p);              // -NaN payloads
    }
    return L;
}
}  // namespace

int main() {
    Lattice Lraw = make_lattice();
    // sort the lattice into the documented IEEE total order: -NaNs first,
    // then non-NaNs ascending (-0 strictly before +0), +NaNs last — so the
    // pairwise monotonicity check below is well-formed
    std::vector<std::uint32_t> neg_nan, non_nan, pos_nan;
    for (int i = 0; i < Lraw.n; ++i) {
        const std::uint32_t u = Lraw.v[i];
        if (is_nan_bits(u)) ((u >> 31) ? neg_nan : pos_nan).push_back(u);
        else non_nan.push_back(u);
    }
    std::sort(non_nan.begin(), non_nan.end(), [](std::uint32_t a, std::uint32_t b) {
        const float fa = float_of(a), fb = float_of(b);
        if (fa != fb) return fa < fb;
        return (a >> 31) > (b >> 31);  // -0 before +0
    });
    std::vector<std::uint32_t> all = neg_nan;
    all.insert(all.end(), non_nan.begin(), non_nan.end());
    all.insert(all.end(), pos_nan.begin(), pos_nan.end());
    const int n_all = static_cast<int>(all.size());
    std::printf("lattice: %d bit patterns\n", n_all);
    Lraw.n = n_all;
    for (int i = 0; i < n_all; ++i) Lraw.v[i] = all[i];
    int bad_order = 0, bad_round = 0, bad_cross = 0, first = -1;

    for (int i = 0; i < n_all; ++i) {
        const std::uint32_t u = Lraw.v[i];
        // round trips (runtime re-verification of the module's constexpr
        // checks, NaN payloads included)
        if (!topk_fp32_key_detail::round_trips(u)) { ++bad_round; if (first < 0) first = i; }

        const std::uint32_t k_sort = fp32_to_sortable_bits(u);
        const std::uint32_t k_radix = radix_key_bits<false>(u);
        const std::uint32_t k_m6 = m6_radix_key_bits<false>(float_of(u));
        if (k_m6 != k_radix) { ++bad_cross; if (first < 0) first = i; }

        // order property, non-NaN adjacent pairs on the sorted lattice:
        // float order == key order; the -0/+0 tie must also raise keys
        if (i > 0 && !is_nan_bits(u) && !is_nan_bits(Lraw.v[i - 1])) {
            const float fa = float_of(Lraw.v[i - 1]), fb = float_of(u);
            const std::uint32_t ka = fp32_to_sortable_bits(Lraw.v[i - 1]);
            const bool expect_lt = (fa < fb) ? true : (fa > fb) ? false : true;
            if ((ka < k_sort) != expect_lt) { ++bad_order; if (first < 0) first = i; }
        }
        // NaN band boundaries: -NaN keys below -inf, +NaN keys above +inf
        if (is_nan_bits(u)) {
            const bool neg = u >> 31;
            const bool placed = neg ? (k_sort < fp32_to_sortable_bits(0xff800000u))
                                    : (k_sort > fp32_to_sortable_bits(0x7f800000u));
            if (!placed) { ++bad_order; if (first < 0) first = i; }
        }
    }
    std::printf("lattice order/round-trip/cross-vs-M6: %d %d %d -> %s\n",
                bad_order, bad_round, bad_cross,
                (bad_order || bad_round || bad_cross) ? "FAIL" : "PASS");

    // NaN-high mode: both key forms must rank NaNs above +inf
    int bad_nanhigh = 0;
    for (std::uint32_t u :
         {0x7fc00000u, 0xffc00000u, 0x7f800001u, 0xff800001u, 0x7fc00123u}) {
        if (!(sortable_key_bits<true>(u) > sortable_key_bits<true>(0x7f800000u)))
            ++bad_nanhigh;
        if (!(radix_key_bits<true>(u) < radix_key_bits<true>(0x7f800000u)))
            ++bad_nanhigh;  // radix takes smallest first: NaN key BELOW +inf's
    }
    std::printf("NAN_HIGH mode (NaN above +inf in both selectors): %s\n",
                bad_nanhigh ? "FAIL" : "PASS");

    // negative control: the DESCENDING (ascending-key) expectation must
    // disagree with the radix mapping on non-trivial input — key direction
    // is measured, not assumed
    const std::uint32_t u = bits_of(1.0f);
    const bool flip_differs =
        radix_key_bits<false>(u) != fp32_to_sortable_bits(u);
    std::printf("negative control (radix direction vs sortable disagrees): %s\n",
                flip_differs ? "PASS (direction measured)"
                             : "FAIL (blind test)");

    const bool ok = (bad_order == 0) && (bad_round == 0) && (bad_cross == 0) &&
                    (bad_nanhigh == 0) && flip_differs;
    std::printf("topk_fp32_key probe: %s\n", ok ? "PASS" : "FAIL");
    return ok ? 0 : 1;
}
