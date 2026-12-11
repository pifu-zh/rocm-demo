// SPDX-License-Identifier: MIT
// Copyright (C) 2024-2026, Advanced Micro Devices, Inc. All rights reserved.
//
// EXCERPT STUB — NOT the real aiter_hip_common.h (732 lines; its own full
// extraction is on the roadmap). aiter_dispatch.h's macros need exactly one
// symbol from it: AITER_CHECK / aiter_detail::check_fail. Text below copied
// verbatim from aiter @ 1eab5ae12 `csrc/include/aiter_hip_common.h`
// (g_aiter_can_throw line 36, AiterThrowGuard lines 44-52, check_fail
// lines 63-79, AITER_CHECK lines 88-95), plus the includes those excerpts
// use. The real file additionally provides HIP_CALL, arch helpers, and
// V# utilities.
#pragma once
#include <hip/hip_runtime.h>
#include <cstdlib>
#include <iostream>
#include <sstream>
#include <stdexcept>
#include <string>

namespace aiter_detail {
inline thread_local bool g_aiter_can_throw = false;

// Makes AITER_CHECK throw instead of abort() for the duration of a scope, and
// restores the previous mode on exit. Use at entry points that are reached from
// a language binding, where a failed check has to surface as a catchable error
// rather than take the process down. Save/restore rather than a plain store:
// the flag is thread-local, and a binding thread is shared with other ops.
class AiterThrowGuard
{
    public:
    AiterThrowGuard() : prev_(g_aiter_can_throw) { g_aiter_can_throw = true; }
    ~AiterThrowGuard() noexcept { g_aiter_can_throw = prev_; }
    AiterThrowGuard(const AiterThrowGuard&)            = delete;
    AiterThrowGuard& operator=(const AiterThrowGuard&) = delete;

    private:
    bool prev_;
};

template <typename... Args>
[[noreturn]] inline void check_fail(const char* file, int line, Args&&... args)
{
    std::ostringstream oss;
    oss << "[AITER] " << file << ":" << line;
    if constexpr(sizeof...(Args) > 0)
    {
        oss << " ";
        (oss << ... << std::forward<Args>(args));
    }
    else
    {
        oss << " check failed";
    }
    std::string msg = oss.str();
    std::cerr << msg << std::endl;
    if(g_aiter_can_throw)
        throw std::runtime_error(msg);
    abort();
}
} // namespace aiter_detail

#define AITER_CHECK(x, ...)                                                          \
    do                                                                               \
    {                                                                                \
        if(!(x)) [[unlikely]]                                                        \
        {                                                                            \
            aiter_detail::check_fail(__FILE__, __LINE__ __VA_OPT__(, ) __VA_ARGS__); \
        }                                                                            \
    } while(0)
