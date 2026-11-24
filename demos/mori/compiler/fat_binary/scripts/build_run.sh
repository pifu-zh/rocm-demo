#!/bin/bash
# B-04: 单源多架构 fat binary 观察
# 注意: gfx908/gfx909/gfx1100 是否被本 clang 支持以实测为准——失败 target 逐个剔除重试
set -e -o pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
RES="$HERE/results"
mkdir -p "$RES"
cd /tmp

# 尝试 target 列表（gfx1030 本机 + 邻近架构观察产物形态）
TARGETS_FULL="gfx908 gfx90a gfx1100"
OK_LIST=""
for t in $TARGETS_FULL; do
  if hipcc --genco --offload-arch=gfx1030 --offload-arch=$t -O2 "$HERE/src/fat_binary.hip" -o /tmp/fb_test_$t.hsaco 2>/dev/null; then
    OK_LIST="$OK_LIST $t"
  else
    rm -f /tmp/fb_test_$t.hsaco
  fi
done
echo "supported extra targets:$OK_LIST"

# 用本机 gfx1030 + 第一个可用额外架构构建正式 fat binary（额外架构排除本机自身）
FIRST=$(echo $OK_LIST | awk "{print \$1}")
if [ -n "$FIRST" ]; then
  hipcc --genco --offload-arch=gfx1030 --offload-arch=$FIRST -O2 \
    "$HERE/src/fat_binary.hip" -o "$RES/fat_binary.hsaco"
  echo "built fat binary: gfx1030 + $FIRST"
else
  hipcc --genco --offload-arch=gfx1030 -O2 \
    "$HERE/src/fat_binary.hip" -o "$RES/fat_binary.hsaco"
  echo "built single-target gfx1030"
fi

echo "=== 产物形态 ==="
BUNDLER=$(command -v clang-offload-bundler || echo /opt/rocm/llvm/bin/clang-offload-bundler)
"$BUNDLER" --list --type=o --input="$RES/fat_binary.hsaco" 2>&1 | head -5 || true
echo "--- ELF headers of carved targets ---"
python3 - "$RES/fat_binary.hsaco" <<'PY'
import sys
data = open(sys.argv[1], "rb").read()
i = data.find(b"__CLANG_OFFLOAD_BUNDLE__")
print(f"bundle magic at: {i} (size {len(data)})")
elfs = [j for j in range(len(data)) if data[j:j+4] == b"\x7fELF"]
print(f"inner ELF offsets: {elfs}")
for j in elfs[:4]:
    mach = data[j+16:j+18]
    print(f"  ELF@{j}: e_machine bytes={mach.hex()}")
PY

echo "=== 运行验证（gfx1030 target 部分仍可执行）==="
# 从 fat binary 解出 gfx1030 部分 → hipModule 实跑
UNPACKED=/tmp/fb_gfx1030.co
"$BUNDLER" --type=o --input="$RES/fat_binary.hsaco" --output="$UNPACKED" \
  --targets=hipv4-amdgcn-amd-amdhsa--gfx1030 --unbundle 2>/dev/null || \
  "$BUNDLER" --type=o --input="$RES/fat_binary.hsaco" --output="$UNPACKED" \
  --targets=hip-amdgcn-amd-amdhsa--gfx1030 --unbundle

cat > /tmp/fb_runner.cpp <<'CPPEOF'
#include <hip/hip_runtime.h>
#include <cstdio>
#include <vector>
int main() {
  hipModule_t mod;
  hipError_t e = hipModuleLoad(&mod, "/tmp/fb_gfx1030.co");
  if (e != hipSuccess) { printf("load FAIL: %s\n", hipGetErrorString(e)); return 2; }
  hipFunction_t fn;
  // hipcc C++ __global__ 符号带修饰（_Z6vecadd...）；Triton 产 kernel 为 extern-C
  // 命名（真实 ABI 观察：两生态的 kernel 命名约定不同）
  e = hipModuleGetFunction(&fn, mod, "_Z6vecaddPKfS0_Pfi");
  if (e != hipSuccess) { printf("getFunc FAIL: %s\n", hipGetErrorString(e)); return 2; }
  const int n = 4096;
  float *a, *b, *c;
  hipMalloc(&a, n*4); hipMalloc(&b, n*4); hipMalloc(&c, n*4);
  std::vector<float> ha(n), hb(n), hc(n);
  for (int i = 0; i < n; ++i) { ha[i] = i; hb[i] = 2*i; }
  hipMemcpy(a, ha.data(), n*4, hipMemcpyHostToDevice);
  hipMemcpy(b, hb.data(), n*4, hipMemcpyHostToDevice);
  void* params[] = {&a, &b, &c, (void*)&n};
  e = hipModuleLaunchKernel(fn, n/256, 1, 1, 256, 1, 1, 0, nullptr, params, nullptr);
  if (e != hipSuccess) { printf("launch FAIL: %s\n", hipGetErrorString(e)); return 2; }
  hipDeviceSynchronize();
  hipMemcpy(hc.data(), c, n*4, hipMemcpyDeviceToHost);
  int mism = 0;
  for (int i = 0; i < n; ++i) if (hc[i] != ha[i] + hb[i]) ++mism;
  printf("fat-binary gfx1030 slice run: mism=%d/%d -> %s\n", mism, n, mism == 0 ? "PASS" : "FAIL");
  return mism == 0 ? 0 : 1;
}
CPPEOF
hipcc -O2 -o /tmp/fb_runner /tmp/fb_runner.cpp 2>/dev/null
/tmp/fb_runner
