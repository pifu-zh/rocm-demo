// fat_binary.hip — 单源多架构编译的 fat binary 形态观察（B-04）
#include <hip/hip_runtime.h>
// mori 对应: src/ops/CMakeLists.txt:80-90（BUILD_OPS_DEVICE AOT 用
// --genco --offload-arch=${GPU_TARGETS} 多 target 列表——hipcc 接受多 target）
// 本 demo 编译同一 kernel 到 3 个架构并观察产物形态
__global__ void vecadd(const float* a, const float* b, float* c, int n) {
  int i = blockIdx.x * blockDim.x + threadIdx.x;
  if (i < n) c[i] = a[i] + b[i];
}
