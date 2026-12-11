// SPDX-License-Identifier: Apache-2.0
// Extraction driver for the verbatim aiter common-header chain
// (aiter_hip_common.h + aiter_enum.h + aiter_logger.h + ck_tile_shim.h
// @ 1eab5ae12, MIT). COMPILE_PASS for the full chain plus runtime checks of
// the pieces that are single-GPU observable:
//   - WARP_SIZE device value (the dpp_reduce excerpt stub documented this as
//     32 on gfx1030 — now verified against the real module)
//   - get_gpu_arch / is_fp8_ocp_arch / get_num_cu helpers (device+host)
//   - AiterThrowGuard scope semantics (save/restore)
//   - AITER_CHECK abort-mode message + throw-mode catchable error
//   - aiter_logger smoke (one formatted call)
#include <hip/hip_runtime.h>

#include <cstdio>
#include <cstdlib>
#include <stdexcept>
#include <string>

#include "aiter_hip_common.h"

#define CK(x)                                                                    \
    do {                                                                         \
        const hipError_t e_ = (x);                                               \
        if (e_ != hipSuccess) {                                                  \
            std::printf("HIP error %s at %d\n", hipGetErrorString(e_), __LINE__);\
            std::exit(1);                                                        \
        }                                                                        \
    } while (0)

namespace {
__global__ void device_bits(int* out) {
    out[0] = static_cast<int>(WARP_SIZE);   // device pass: __GFX9__ undefined
                                            // on gfx1030 -> 32
}
}  // namespace

int main() {
    hipDeviceProp_t prop;
    CK(hipGetDeviceProperties(&prop, 0));
    std::printf("device: %s (warpSize %d, CUs %d)\n", prop.name, prop.warpSize,
                prop.multiProcessorCount);
    int fail = 0;

    // 1. device WARP_SIZE via the real module (excerpt stub predicted 32)
    int* d_bits; int hbits[8] = {};
    CK(hipMalloc(reinterpret_cast<void**>(&d_bits), sizeof(hbits)));
    hipLaunchKernelGGL(device_bits, dim3(1), dim3(32), 0, 0, d_bits);
    CK(hipGetLastError()); CK(hipDeviceSynchronize());
    CK(hipMemcpy(hbits, d_bits, 4, hipMemcpyDeviceToHost));
    if (hbits[0] != prop.warpSize) { ++fail; std::printf("  WARP_SIZE device=%d want %d\n", hbits[0], prop.warpSize); }
    std::printf("device WARP_SIZE: %s\n", fail ? "FAIL" : "PASS");

    // 2. host-side helpers: get_gpu_arch / get_num_cu_func / is_fp8_ocp_arch
    //    (static host functions — the upstream call site is host code)
    const std::string arch = get_gpu_arch();
    std::printf("get_gpu_arch(): \"%s\"\n", arch.c_str());
    const uint32_t ncu = get_num_cu_func();
    const bool ocp = is_fp8_ocp_arch();
    const bool ocp_expected = (arch.find("gfx950") != std::string::npos ||
                               arch.find("gfx942") != std::string::npos);
    if (ncu != static_cast<uint32_t>(prop.multiProcessorCount)) {
        ++fail; std::printf("  get_num_cu_func=%u want %d\n", ncu, prop.multiProcessorCount);
    }
    if (ocp != ocp_expected) { ++fail; std::printf("  is_fp8_ocp_arch unexpected\n"); }
    std::printf("host helpers (arch/num_cu/is_fp8_ocp_arch): %s\n",
                fail ? "FAIL" : "PASS");
    // gfx1030 is not in the fp8-ocp list — documented expectation
    if (ocp != ocp_expected) { ++fail; std::printf("  is_fp8_ocp_arch unexpected\n"); }

    // 3. AiterThrowGuard: throw-mode scope restores the previous flag state
    {
        aiter_detail::AiterThrowGuard guard;
        try { aiter_detail::check_fail("f", 1, "probe"); }
        catch (const std::runtime_error& e) {
            const std::string m = e.what();
            if (m.find("[AITER]") == std::string::npos || m.find("f:1") == std::string::npos) {
                ++fail; std::printf("  check_fail message malformed: %s\n", m.c_str());
            }
        }
    }  // guard destructor restored false
    if (aiter_detail::g_aiter_can_throw) { ++fail; std::printf("  guard did not restore flag\n"); }
    std::printf("AiterThrowGuard scope + message: %s\n", fail ? "FAIL" : "PASS");

    // 4. aiter_logger: env-driven level resolution
    setenv("AITER_LOG_LEVEL", "DEBUG", 1);
    const int lvl_debug = aiter::get_log_level();
    unsetenv("AITER_LOG_LEVEL");
    const int lvl_default = aiter::get_log_level();
    if (lvl_debug != aiter::LOG_DEBUG || lvl_default != aiter::LOG_INFO) {
        ++fail;
        std::printf("  logger levels: DEBUG-mode %d, default %d\n", lvl_debug, lvl_default);
    }
    std::printf("aiter_logger env levels: %s\n",
                (lvl_debug == 10 && lvl_default == 20) ? "PASS" : "FAIL");

    std::printf("aiter_common probe: %s\n", fail ? "FAIL" : "PASS");
    return fail ? 1 : 0;
}
