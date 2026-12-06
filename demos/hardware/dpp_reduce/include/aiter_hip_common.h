// SPDX-License-Identifier: MIT
// Copyright (C) 2024-2026, Advanced Micro Devices, Inc. All rights reserved.
//
// EXCERPT STUB — NOT the real aiter_hip_common.h (732 lines; its own
// extraction is on the roadmap). hip_reduce.h uses exactly one symbol from
// it: WarpSizeValue / WARP_SIZE. The text below is copied verbatim from
// aiter @ 1eab5ae12 `csrc/include/aiter_hip_common.h` lines 623-650
// (declaration + struct + constant), minus the host-runtime helper
// get_warp_size_func() whose DEFINITION lives deeper in that file — the
// host pass takes the __builtin_is_constant_evaluated() branch and never
// calls it, so the driver must not use WARP_SIZE in host runtime code
// (same warning as upstream's own comment).
#pragma once
#include <hip/hip_runtime.h>

static uint32_t get_warp_size_func();

struct WarpSizeValue
{
    __host__ __device__ constexpr operator int() const
    {
#if defined(__HIP_DEVICE_COMPILE__)
#if defined(__GFX9__)
        return 64;
#else
        return 32;
#endif
#else
        if(__builtin_is_constant_evaluated())
        {
            return 64; // host pass fallback
        }
        return static_cast<int>(get_warp_size_func());
#endif
    }
};

// WARNING: Do not use WARP_SIZE as const/constexpr in host code;
// it will take the host-pass fallback path and cause a compile error.
inline constexpr WarpSizeValue WARP_SIZE{};
