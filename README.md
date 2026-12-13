# RISC-V 与可重构脉动阵列 SoC

在 EGO1（XC7A35T）上，自研五级 RV32I + Zmmul 处理器执行推理固件，调度 DMA 和 INT8 × INT8 → INT32 脉动阵列。默认配置保留 4×4 Output Stationary 基线。阶段④增加 8×8 配对乘法、双缓冲和四路最大值指令 MAX4。

[项目需求 V1.2](扩展实验.md) · [阶段④实验记录](docs/阶段四.md) · [RISC-V 核](rtl/cpu/rv32_core.v) · [阵列控制器](rtl/array/os_accel.v) · [SoC 顶层](rtl/soc/inference.v)

## 已冻结的 EGO1 实板版本

`main` 保留 50 MHz 基线，100 MHz 流式设计在 `perf/stream-im2col-ppu-100mhz` 分支继续开发。复现实板结果时，请选择下表中的 Tag。两个版本均使用 Fashion-MNIST 官方测试集首图，预测为 9（短靴），十项分数与定点参考一致。

| Tag | 提交 | 板上 CONFIG | 纯 CPU | 8×8 加速 | 同版加速比 |
|---|---|---|---:|---:|---:|
| [v4.0-50mhz](https://github.com/LilywantbecomeNIUBI/fpga-lab2/tree/v4.0-50mhz) | `0014c72` | `0x308` | 69.54842 ms | 7.76560 ms | 8.96× |
| [v5.0-100mhz](https://github.com/LilywantbecomeNIUBI/fpga-lab2/tree/v5.0-100mhz) | `3d3ce7b` | `0xF08` | 36.75109 ms | 0.15664 ms | 234.62× |

两版加速路径的周期数分别为 388,280 和 15,664，按各自标称时钟折算，后者快 49.58 倍。以上时间均不含串口传输。详见 [50 MHz 实验记录](docs/阶段四.md) 和 [100 MHz 实验记录](docs/流式推理.md)。

在干净的工作区执行 `git fetch origin --tags`，再任选一组命令。仅回放实板数据需要 Python 3.10+，构建 bit 还需要下文列出的工具和课程 IP。

```powershell
# 50 MHz
git switch --detach v4.0-50mhz
python infer.py --fashion --pmu --verify examples/ego1_fashion.hex
python soc.py --side 8 --packed --fast --fashion --build

# 100 MHz
git switch --detach v5.0-100mhz
python infer.py --fashion --pmu --verify examples/ego1_stream_fashion.hex
python soc.py --side 8 --packed --stream --fashion --mhz100 --build
```

验证完执行 `git switch main` 回到 50 MHz，或执行 `git switch perf/stream-im2col-ppu-100mhz` 继续开发。Tag 保存源码和回包。原始 bit、固件和 Vivado 报告保存在本地 `out/frozen/<Tag>.zip` 的 `hardware/` 目录，归档内的 `VERSION.txt` 记录提交和 bit 的 SHA-256。构建命令会改写常规输出目录，请保留归档。

## 50 MHz 历史实测

两行分别使用各自测试集的首张图。每行的两种模式在相同 bit、相同输入和 50 MHz 核心时钟下运行，计时包含调度、搬运与后处理，不含网页 UART。十个分类分数均与 Python 定点参考逐位一致。

| 模型与配置 | 预测 | 纯 CPU | CPU + 阵列 | 整次加速比 |
|---|---|---:|---:|---:|
| MNIST · 4×4 | 7 | 69.40726 ms | 10.02656 ms | 6.92× |
| Fashion-MNIST · 8×8 打包双缓冲 | 9，短靴 | 69.54842 ms | 7.76560 ms | 8.96× |

同一张 MNIST 图上的配置对比见[阶段④记录](docs/阶段四.md)。Tiny-Transformer 已完成 64 条组合指令的整机 RTL 仿真。面板交互、WS/IS、INT16 和 AXI4 读突发仅做了仿真。

## 回放与验证

在仓库根目录执行。前两条只需 Python 3.10+，第三条还需要 Icarus Verilog 12 的 `iverilog` 和 `vvp`。

```powershell
python dashboard.py --interactive
python infer.py --fashion --pmu --verify examples/ego1_fashion.hex
python phase4.py
```

仪表盘默认回放[实板回包](examples/)。按 `c` 切换纯 CPU 和协同模式，`m` 切换模型，`q` 退出。远程教学平台已验证网页 HEX 收发，Python 直连仍待验证。

## 50 MHz 基线构建与上板

复现下述基线先执行 `git switch --detach v4.0-50mhz`。完整构建使用 Windows、Vivado 2022.2、[Zig 0.13.0 和指令测试环境](tests/cpu/README.md)。将本仓库和实验一放在同一父目录，保留 `../实验一/工程/EGO1_UART回显` 中的课程 IP 和 XDC。Vivado 安装路径在 [integrate.py](integrate.py) 中设置。

```powershell
python soc.py --side 8 --packed --fast --fashion --build
```

平台仿真、实现和时序检查通过后，输出 `out/soc8_packed_fast_fashion/ego1_soc.bit`。上板步骤与各配置资源见[阶段④记录](docs/阶段四.md)。Git 仓库包含训练后的权重、测试输入和实板回包。课程 IP、原始数据集、bit 和本机构建报告留在本地。

## 工程导航

| 内容 | 入口 |
|---|---|
| RTL | [CPU](rtl/cpu/) · [阵列](rtl/array/) · [串口与存储](rtl/link/) · [DMA 和整机](rtl/soc/) · [独立实验](rtl/research/) |
| 硬件与固件 | [板级封装和 Tcl](board/) · [CNN](firmware/infer.c) · [Tiny-Transformer](firmware/tiny.c) |
| 模型 | [CNN 训练与定点参考](cnn/) · [中文指令分类](tiny/) |
| 统一接口 | 修改 [interface.json](interface.json) 后运行 `python gen.py`，同步提交 [generated/](generated/) |
| 验证 | [阶段④回归](phase4.py) · [模块测试](tests/) · [仪表盘](dashboard.py) |

[初始设计与预算](docs/设计.md) · [① 平台与架构](docs/阶段一.md) · [② 核心模块](docs/阶段二.md) · [③ SoC 与推理](docs/阶段三.md) · [④ 优化与交付](docs/阶段四.md)
