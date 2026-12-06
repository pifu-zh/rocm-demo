// SPDX-License-Identifier: MIT
// Minimal stub of aiter `csrc/kernels/mha_native/runner/params.hpp` — exists
// only so the verbatim copy of op_lds.hpp resolves its original include path.
// op_lds.hpp itself references no params:: symbols (the layout constants it
// uses are inline literals: 2304 elems / 4608 bytes per buffer). The real
// params.hpp carries the FMHA launch geometry, which the driver hardcodes to
// the same values (256 threads = 4 warps x 64 lanes, wave64).
#pragma once
