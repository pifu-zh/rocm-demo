// hip_module_runner.cpp — 用 hipModule API 加载 Triton 产出的 hsaco 并启动
// （Triton 标准运行路径: Python 侧 torch 运行时做同样的事；本 demo 用裸 HIP
// module API 等价替代——同时证明 Triton 的 gfx1030 code object 可被 HIP 运行时消费）
#include <hip/hip_runtime.h>
#include <cstdio>
#include <vector>

int main(int argc, char** argv) {
  setvbuf(stdout, NULL, _IONBF, 0);
  const char* hsaco = argv[1];
  const char* kname = argv[2];
  const int n = 4096;

  hipDeviceProp_t prop;
  if (hipGetDeviceProperties(&prop, 0) != hipSuccess) return 1;
  printf("device=%s warpSize=%d\n", prop.gcnArchName, prop.warpSize);

  hipModule_t mod;
  hipError_t e = hipModuleLoad(&mod, hsaco);
  if (e != hipSuccess) { printf("hipModuleLoad FAIL: %s\n", hipGetErrorString(e)); return 2; }
  hipFunction_t fn;
  e = hipModuleGetFunction(&fn, mod, kname);
  if (e != hipSuccess) { printf("hipModuleGetFunction(%s) FAIL: %s\n", kname, hipGetErrorString(e)); return 2; }

  unsigned int *dX, *dY, *dO;
  if (hipMalloc(&dX, n * 4) != hipSuccess) return 1;
  if (hipMalloc(&dY, n * 4) != hipSuccess) return 1;
  if (hipMalloc(&dO, n * 4) != hipSuccess) return 1;
  std::vector<unsigned int> hX(n), hY(n), hO(n, 0xdeadbeef);
  for (int i = 0; i < n; ++i) { hX[i] = i; hY[i] = 2 * i + 1; }
  hipMemcpy(dX, hX.data(), n * 4, hipMemcpyHostToDevice);
  hipMemcpy(dY, hY.data(), n * 4, hipMemcpyHostToDevice);

  int nArg = n;
  // Triton 3.5 内核元数据（amdhsa.kernels）显示 6 参: 4 用户 + 2 隐藏指针
  // （global scratch 等——即使不用也要占位），kernarg_segment_size=48
  void* gscratch = nullptr;
  void* launch2 = nullptr;
  void* params[] = {&dX, &dY, &dO, &nArg, &gscratch, &launch2};
  // 元数据 max_flat_workgroup_size=128（num_warps=4）——BLOCK=1024 是"每程序元素数"，
  // 每程序 128 线程 strided 覆盖；grid = n/1024
  unsigned grid = (unsigned)(n / 1024);
  e = hipModuleLaunchKernel(fn, grid, 1, 1, 128, 1, 1, 0, nullptr, params, nullptr);
  if (e != hipSuccess) { printf("launch FAIL: %s\n", hipGetErrorString(e)); return 2; }
  hipDeviceSynchronize();
  hipMemcpy(hO.data(), dO, n * 4, hipMemcpyDeviceToHost);

  int mism = 0;
  for (int i = 0; i < n; ++i) if (hO[i] != hX[i] + hY[i]) ++mism;
  printf("triton kernel run: mism=%d/%d (expect x+y) -> %s\n", mism, n,
         mism == 0 ? "PASS" : "FAIL");
  return mism == 0 ? 0 : 1;
}
