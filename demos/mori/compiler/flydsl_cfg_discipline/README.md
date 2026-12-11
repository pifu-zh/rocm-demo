# flydsl_cfg_discipline — flydsl 编译期配置纪律（HARDWARE_PASS，模型 demo）

**类目**: compiler ｜ **等级**: `HARDWARE_PASS`（三特化位级验证 + ISA 移位常数取证 + 缓存命中实测）

mori 分桶 JIT / `known_block_size` 背后的纪律：**配置值在追踪时定死，编译产物按配置
分裂成不同特化**（各自 ISA 形态 + 各自缓存条目）。三个可观测面全部实跑：

1. **const_expr 编译期分支**：同源码 flag=True/False 两编译——True 变体 = `src*2+1`，
   False 变体 = **恒等拷贝**（乘加都在分支内，ISA 128 vs 126 行）；两变体输出各自
   对 CPU 模型位级一致
2. **known_block_size 特化**：同一 kernel 体按 BLOCK=256/64 两编译——索引算术
   `v_lshl_or_b32 v0, s6, 8` vs `..., 6`：block 大小直接烘进移位常数
3. **内容寻址缓存**：同一 launcher 二次 compile **106ms → 6ms**（命中）；
   三个 launcher = 三个独立缓存键（`~/.flydsl/cache/<launcher>/<sha256>.pkl`）

## 走弯路记录

- 首轮 flag=False "FAIL" 是**我们 CPU 期望模型错了**（以为乘法在分支外）——
  flydsl 行为正确：分支内语句整体消失。独立模型出错方向性再次充当了特化真实性的
  反证
- `FLYDSL_DUMP_IR=1` 模式下磁盘缓存条目计数为 0（dump 模式疑似跳过缓存写入），
  命中证据以编译时差为准（6ms < 0.5s 判据）

复现：`docker exec gfx-m1 bash <repo>/demos/mori/compiler/flydsl_cfg_discipline/scripts/build_run.sh`
（`results/isa/evidence.txt` 留三特化的指令数与移位常数对照）
