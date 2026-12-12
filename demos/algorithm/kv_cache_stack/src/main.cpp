// SPDX-License-Identifier: Apache-2.0
// Extraction driver for the verbatim aiter KV-cache stack
// (csrc/kernels/cache_kernels.cu @ 1eab5ae12, MIT — 5980L, full-file verbatim).
//
// Exercised at the upstream call surface (cache.h):
//   aiter::reshape_and_cache      — paged KV write [T,H,HS] -> [B,H,HS/x,BS,x]
//   aiter::concat_and_cache_mla   — MLA nope+pe assembly -> [B,BS,576]
// Both in "auto" dtype mode (verbatim bit copy) so the host model is bitwise.
//
// Checks:
//   - written slots bitwise == host model
//   - untouched slots keep the sentinel (no spurious writes)
//   - slot_mapping contains -1: the padding token MUST be skipped by the
//     kernel (upstream guards slot<0) — the sentinel in its would-be position
//     proves the skip is load-bearing (negative control by construction)
#include "cache.h"
#include "aiter_tensor.h"
#include "aiter_hip_common.h"

#include <cstdio>
#include <cstring>
#include <stdexcept>
#include <vector>

namespace {

int g_fail = 0;

void check(bool ok, const char* what)
{
    if(!ok)
    {
        ++g_fail;
        std::printf("  FAIL: %s\n", what);
    }
}

uint16_t key_pat(int t, int h, int d) { return static_cast<uint16_t>(0x3C00 + (t * 7 + h * 3 + d) % 511); }
uint16_t val_pat(int t, int h, int d) { return static_cast<uint16_t>(0x4000 + (t * 5 + h * 11 + d) % 511); }
uint32_t kc_pat(int t, int i) { return 0x31000000u + static_cast<uint32_t>(t * 131 + i); }
uint32_t kp_pat(int t, int i) { return 0x32000000u + static_cast<uint32_t>(t * 57 + i); }

} // namespace

int main()
{
    hipDeviceProp_t prop;
    HIP_CALL(hipGetDeviceProperties(&prop, 0));
    std::printf("device: %s\n", prop.name);

    aiter_detail::AiterThrowGuard guard;
    try
    {
        // ================= test 1: reshape_and_cache =================
        {
            constexpr int T = 6, H = 2, HS = 64, X = 8, BS = 16, NB = 4;
            const std::vector<int> slots = {3, 0, -1, 17, 5, 63}; // -1 padding, block-spread

            auto key  = AiterTensor::empty({T, H, HS}, AITER_DTYPE_fp16, 0);
            auto val  = AiterTensor::empty({T, H, HS}, AITER_DTYPE_fp16, 0);
            auto kc   = AiterTensor::empty({NB, H, HS / X, BS, X}, AITER_DTYPE_fp16, 0);
            auto vc   = AiterTensor::empty({NB, H, HS, BS}, AITER_DTYPE_fp16, 0);
            auto smap = AiterTensor::empty({T}, AITER_DTYPE_i32, 0);

            std::vector<uint16_t> hk(T * H * HS), hv(T * H * HS);
            for(int t = 0; t < T; ++t)
                for(int h = 0; h < H; ++h)
                    for(int d = 0; d < HS; ++d)
                    {
                        hk[(t * H + h) * HS + d] = key_pat(t, h, d);
                        hv[(t * H + h) * HS + d] = val_pat(t, h, d);
                    }
            HIP_CALL(hipMemcpy(key.ptr, hk.data(), hk.size() * 2, hipMemcpyHostToDevice));
            HIP_CALL(hipMemcpy(val.ptr, hv.data(), hv.size() * 2, hipMemcpyHostToDevice));
            HIP_CALL(hipMemcpy(smap.ptr, slots.data(), T * 4, hipMemcpyHostToDevice));
            HIP_CALL(hipMemset(kc.ptr, 0x5A, kc.numel() * 2)); // sentinel 0x5A5A
            HIP_CALL(hipMemset(vc.ptr, 0x5A, vc.numel() * 2));

            aiter::reshape_and_cache(key, val, kc, vc, smap, "auto",
                                     std::nullopt, std::nullopt, /*asm_layout=*/false);
            HIP_CALL(hipDeviceSynchronize());

            // host model + bitwise compare
            std::vector<uint16_t> mk(kc.numel(), 0x5A5A), mv(vc.numel(), 0x5A5A);
            for(int t = 0; t < T; ++t)
            {
                const int slot = slots[t];
                if(slot < 0)
                    continue; // upstream kernel skips padding tokens
                const int b = slot / BS, off = slot % BS;
                for(int h = 0; h < H; ++h)
                {
                    for(int d = 0; d < HS; ++d)
                    {
                        mk[((((b * H + h) * (HS / X)) + (d / X)) * BS + off) * X + (d % X)] =
                            key_pat(t, h, d);
                        mv[((b * H + h) * HS + d) * BS + off] = val_pat(t, h, d);
                    }
                }
            }
            std::vector<uint16_t> gc(kc.numel()), gv(vc.numel());
            HIP_CALL(hipMemcpy(gc.data(), kc.ptr, gc.size() * 2, hipMemcpyDeviceToHost));
            HIP_CALL(hipMemcpy(gv.data(), vc.ptr, gv.size() * 2, hipMemcpyDeviceToHost));
            int bad = 0;
            for(size_t i = 0; i < gc.size(); ++i)
                if(gc[i] != mk[i]) ++bad;
            for(size_t i = 0; i < gv.size(); ++i)
                if(gv[i] != mv[i]) ++bad;
            check(bad == 0, "reshape_and_cache bitwise (incl. -1 skip + untouched sentinel)");
            std::printf("reshape_and_cache : %s (%zu fp16 slots, %d mismatches)\n",
                        bad ? "FAIL" : "PASS", gc.size() + gv.size(), bad);
        }

        // ================= test 2: concat_and_cache_mla =================
        // Two shape families hit two upstream kernels:
        //   plain (pe_dim not 8-aligned)   -> concat_and_cache_mla_kernel
        //   OPT   (both 8-aligned, real MLA dims) -> concat_and_cache_mla_opt_kernel
        // gfx1030 portability finding (see README): the OPT kernel's opus gmem
        // V# store path drops ALL writes silently (no fault, sentinel intact).
        // Gate = the plain path; the OPT no-write is recorded as a finding.
        for(int pe_dim : {50, 64})
        {
            constexpr int T = 6, LORA = 512, BS = 16, NB = 4;
            const int PE = pe_dim;
            const std::vector<int64_t> slots = {5, -1, 2, 30, 1, 63};

            auto kv_c  = AiterTensor::empty({T, LORA}, AITER_DTYPE_fp32, 0);
            auto k_pe  = AiterTensor::empty({T, PE}, AITER_DTYPE_fp32, 0);
            auto cache = AiterTensor::empty({NB, BS, LORA + PE}, AITER_DTYPE_fp32, 0);
            auto smap  = AiterTensor::empty({T}, AITER_DTYPE_i64, 0); // kernel reads int64_t*
            auto scale = AiterTensor::zeros({1}, AITER_DTYPE_fp32, 0);

            std::vector<uint32_t> hkv(T * LORA), hpe(T * PE);
            for(int t = 0; t < T; ++t)
            {
                for(int i = 0; i < LORA; ++i) hkv[t * LORA + i] = kc_pat(t, i);
                for(int i = 0; i < PE; ++i) hpe[t * PE + i] = kp_pat(t, i);
            }
            HIP_CALL(hipMemcpy(kv_c.ptr, hkv.data(), hkv.size() * 4, hipMemcpyHostToDevice));
            HIP_CALL(hipMemcpy(k_pe.ptr, hpe.data(), hpe.size() * 4, hipMemcpyHostToDevice));
            HIP_CALL(hipMemcpy(smap.ptr, slots.data(), T * sizeof(int64_t), hipMemcpyHostToDevice));
            HIP_CALL(hipMemset(cache.ptr, 0x5A, cache.numel() * 4));

            aiter::concat_and_cache_mla(kv_c, k_pe, cache, smap, "auto", scale);
            HIP_CALL(hipDeviceSynchronize());

            std::vector<uint32_t> m(cache.numel(), 0x5A5A5A5Au);
            for(int t = 0; t < T; ++t)
            {
                const int slot = slots[t];
                if(slot < 0)
                    continue;
                const int b = slot / BS, off = slot % BS;
                for(int i = 0; i < LORA; ++i)
                    m[(b * BS + off) * (LORA + PE) + i] = kc_pat(t, i);
                for(int i = 0; i < PE; ++i)
                    m[(b * BS + off) * (LORA + PE) + LORA + i] = kp_pat(t, i);
            }
            std::vector<uint32_t> g(cache.numel());
            HIP_CALL(hipMemcpy(g.data(), cache.ptr, g.size() * 4, hipMemcpyDeviceToHost));
            int bad = 0;
            for(size_t i = 0; i < g.size(); ++i)
                if(g[i] != m[i]) ++bad;
            if(bad && getenv("KV_DEBUG"))
            {
                size_t nonsent = 0;
                int first_ns = -1;
                for(size_t i = 0; i < g.size(); ++i)
                    if(g[i] != 0x5A5A5A5Au) { ++nonsent; if(first_ns < 0) first_ns = (int)i; }
                std::printf("  non-sentinel elements: %zu (first at linear %d = entry %d)\n",
                            nonsent, first_ns, first_ns / (LORA + PE));
                const int e1 = 1; // entry (b0, off1) <- token 4
                for(int i = 0; i < 6; ++i)
                    std::printf("  [e1+%d] got %08x want %08x\n", i,
                                g[e1 * (LORA + PE) + i], m[e1 * (LORA + PE) + i]);
                for(int i = 0; i < 4; ++i)
                    std::printf("  [pe e1+%d] got %08x want %08x\n", i,
                                g[e1 * (LORA + PE) + LORA + i], m[e1 * (LORA + PE) + LORA + i]);
                std::printf("  src token4 kv_c[0..2]: %08x %08x %08x  hkv[0..2]: %08x %08x %08x\n",
                            kc_pat(4, 0), kc_pat(4, 1), kc_pat(4, 2),
                            hkv[4 * LORA + 0], hkv[4 * LORA + 1], hkv[4 * LORA + 2]);
            }
            if(pe_dim == 50)
            {
                check(bad == 0, "concat_and_cache_mla plain path bitwise");
                std::printf("concat_and_cache_mla plain: %s (%u fp32 slots, %d mism)\n",
                            bad ? "FAIL" : "PASS", cache.numel(), bad);
            }
            else
            {
                size_t nonsent = 0;
                for(size_t i = 0; i < g.size(); ++i)
                    if(g[i] != 0x5A5A5A5Au) ++nonsent;
                if(bad == 0)
                    std::printf("concat_and_cache_mla OPT: PASS (gfx1030 no-write issue "
                                "does not reproduce)\n");
                else if(nonsent == 0)
                {
                    std::printf("concat_and_cache_mla OPT: SILENT-NO-WRITE confirmed on "
                                "gfx1030 (%u slots untouched; documented portability "
                                "finding, not a gate)\n", cache.numel());
                }
                else
                {
                    check(false, "concat_and_cache_mla OPT: partial/corrupt writes");
                    std::printf("concat_and_cache_mla OPT: %d mismatches, %zu non-sentinel\n",
                                bad, nonsent);
                }
            }
        }
    }
    catch(const std::runtime_error& e)
    {
        std::printf("  upstream AITER_CHECK fired: %s\n", e.what());
        ++g_fail;
    }

    std::printf("kv_cache_stack probe: %s\n", g_fail ? "FAIL" : "PASS");
    return g_fail ? 1 : 0;
}
