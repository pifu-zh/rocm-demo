// SPDX-License-Identifier: Apache-2.0
// Extraction driver for the verbatim aiter modules aiter_dispatch.h +
// aiter_enum.h (@ 1eab5ae12, MIT) — the AT_DISPATCH-style dtype/vec-size
// macro family (upstream callers: rmsnorm_quant_kernels.cu, quant_mxfp4.cu,
// quant_mxfp6_gemm.cu, fused_qk_norm.cu, fused_qknorm_idxrqknorm.cu).
//
// Checks (all at the upstream call surface):
//   - FLOATING16 / FLOATING_TYPES ladders bind scalar_t to the documented
//     cpp_type per dtype slot (__half / hip_bfloat16 / float)
//   - VEC_SIZE ladder exposes constexpr VEC_SIZE 32..1
//   - unsupported dtype hits the AITER_CHECK error path; under
//     AiterThrowGuard it surfaces as a catchable runtime_error carrying the
//     dispatch NAME and the dtype string
#include <hip/hip_fp16.h>
#include <hip/hip_bfloat16.h>

#include <cstdio>
#include <cstring>
#include <stdexcept>
#include <string>

#include "aiter_hip_common.h"   // upstream include order: common before dispatch
#include "aiter_dispatch.h"

namespace {
int g_fail = 0;
void expect(bool ok, const char* what) {
    if (!ok) { ++g_fail; std::printf("  FAIL: %s\n", what); }
}

template <typename T> constexpr int type_slot();
template <> constexpr int type_slot<__half>() { return 1; }
template <> constexpr int type_slot<hip_bfloat16>() { return 2; }
template <> constexpr int type_slot<float>() { return 0; }
}  // namespace

int main() {
    std::printf("device: host-only dispatch module\n");

    // 1. FLOATING16 ladder: fp16 -> __half, bf16 -> hip_bfloat16
    int slot = -1;
    {
        AiterDtype d = AITER_DTYPE_fp16;
        AITER_DISPATCH_FLOATING16_TYPES_rmTorch(d, "fp16 slot", [&] {
            slot = type_slot<scalar_t>();
        });
    }
    expect(slot == 1, "FLOATING16: AITER_DTYPE_fp16 binds scalar_t=__half");
    slot = -1;
    {
        AiterDtype d = AITER_DTYPE_bf16;
        AITER_DISPATCH_FLOATING16_TYPES_rmTorch(d, "bf16 slot", [&] {
            slot = type_slot<scalar_t>();
        });
    }
    expect(slot == 2, "FLOATING16: AITER_DTYPE_bf16 binds scalar_t=hip_bfloat16");

    // 2. FLOATING_TYPES (VLLM_ ladder): fp32 -> float
    slot = -1;
    {
        AiterDtype d = AITER_DTYPE_fp32;
        VLLM_DISPATCH_FLOATING_TYPES_rmTorch(d, "fp32 slot", [&] {
            slot = type_slot<scalar_t>();
        });
    }
    expect(slot == 0, "FLOATING_TYPES: AITER_DTYPE_fp32 binds scalar_t=float");

    // 3. VEC_SIZE ladder: constexpr VEC_SIZE visible per slot, 32..1
    int vec_fail = 0;
    for (int vc : {32, 16, 8, 4, 2, 1}) {
        int seen = -1;
        {
            AiterDtype d = AITER_DTYPE_fp16;
            AITER_DISPATCH_FLOATING16_TYPES_rmTorch(d, "vec", [&] {
                AITER_DISPATCH_CASE_VEC_SIZE_rmTorch(
                    vc, do { seen = static_cast<int>(VEC_SIZE); } while (0);)
            });
        }
        if (seen != vc) ++vec_fail;
    }
    expect(vec_fail == 0, "VEC_SIZE ladder 32..1 binds constexpr VEC_SIZE");

    // 4. error path: non-floating dtype under the FLOATING16 macro throws
    //    with the dispatch NAME and the dtype string in the message
    bool threw = false;
    std::string msg;
    {
        aiter_detail::AiterThrowGuard guard;
        try {
            AiterDtype d = AITER_DTYPE_u8;
            AITER_DISPATCH_FLOATING16_TYPES_rmTorch(
                d, "float16-only kernel", [&] { (void)0; });
        } catch (const std::runtime_error& e) {
            threw = true;
            msg = e.what();
        }
    }
    expect(threw, "error path: unsupported dtype throws under AiterThrowGuard");
    expect(msg.find("float16-only kernel") != std::string::npos,
           "error message carries the dispatch NAME");
    expect(msg.find("u8") != std::string::npos,
           "error message carries the dtype string (AiterDtype_to_str)");

    std::printf("aiter_dispatch probe: %s\n", g_fail ? "FAIL" : "PASS");
    return g_fail ? 1 : 0;
}
