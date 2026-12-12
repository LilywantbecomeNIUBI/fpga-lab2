# 实验二 · RISC-V 与 4×4 脉动阵列 SoC

按 [V1.2](扩展实验.md) 完成了[阶段③ SoC 与推理](阶段三.md)。[五级 RISC-V](rtl/cpu/rv32_core.v) 执行 [CNN 固件](firmware/infer.c)，在[整机](rtl/soc/inference.v)内自主调度 DMA 和 [4×4 OS 阵列](rtl/array/os_accel.v)。远程 EGO1 上同一张 MNIST 图，两种模式均预测为 7，十项得分逐位一致，含搬运与调度的板上加速比为 6.92×。

## 阶段③ · 本地复核实板数据

从实验二目录执行，只需 Python 3.10+。整机仿真、训练、构建及串口操作见[复现说明](阶段三.md)。

```powershell
python infer.py --verify examples/ego1_soc.hex
python infer.py --cpu --seq 32 --verify examples/ego1_cpu.hex
```

## 阶段② · 独立加速器与 CPU

独立加速器的数据通路为远程 EGO1 → 课程平台 IP → 8 字节应用帧 → BRAM → 4×4 OS 阵列 → C 存储器 → 分包响应。该版本的 CPU 只在独立测试环境运行。

### 从实验二目录运行

```powershell
python regress.py
python regress.py --full
python integrate.py --build
python host.py examples/os4.json --save out/requests.hex
python host.py examples/os4.json --verify examples/ego1_os4.hex
```

- 第一行只需 Python 3.10+ 和 Icarus Verilog。依次检查接口生成物、数值与协议单测、阵列、模型与真实串口链路、四个连续任务及 CPU 差分。
- --full 增加 [Zig 和上游测试](tests/cpu/README.md)、独立 CPU 软件矩阵及远程平台封装仿真。--baud 附加真实分频的串行回归。实验一和实验二目录保持相邻。
- --build 在平台封装仿真通过后调用 Vivado 2022.2，支持 --vivado 指定 vivado.bat。只使用当次命令成功生成的 out/vivado/ego1_gemm.bit。CPU 单独用 python cpu_ooc.py 生成 OOC 报告，不进入该 bit。
- 上板前核对当次时序、DRC、资源和布线报告。平台选 ego1、230400 8N1、HEX，上传独立加速器 bit，开启采样以观察诊断灯。逐行发送 requests.hex，收到完整 8 字节应答后再发下一行。重试只重发原帧，序号冲突时换 --seq 起点重建任务。
- 网页只保留最近 128 B。每帧记录最新 8 B，按序写入 replies.hex。也可每 16 帧记录一次完整窗口，最后只取余下的新字节。4×4 示例共 38 帧，分组保存 128 + 128 + 48 B。执行 `python host.py examples/os4.json --verify replies.hex` 检查 CRC、序号、ACK、完成状态、有效 MAC、周期及全部有符号输出。

优化版可用 `python host.py examples/os4.json --burst --k-chunk 3 --save out/split.hex` 生成突发写与两段 K 累加任务。复验时使用相同选项。原始实板回包对应 ebe3e0b，优化版尚未上板。详见[新旧数据对照](阶段二.md)。

## 设计和验证入口

| 范围 | 文件 |
|---|---|
| 统一定义 | [interface.json](interface.json) 改后运行 python gen.py，更新 C、Verilog 和 Python 常量 |
| 计算模型 | [gemm.py](gemm.py)、[阶段一记录](阶段一.md)、[初始预算](设计.md) |
| 阵列与分块 | [PE、阵列和控制器](rtl/array/README.md) |
| 串口与存储 | [协议和独立测试](tests/link/README.md)、[实际连接](rtl/standalone.v) |
| CPU | [独立验证说明及开源许可证](tests/cpu/README.md) |
| 板级 | [顶层](board/ego1_gemm.v)、[构建](integrate.py)、[阶段②记录](阶段二.md) |

独立版 A/B 各 2 份双口镜像，C 单口写回另设同步读口，共 5 个 RAMB36。LED0 指示运行，LED1 忙，LED2/3 锁存最近任务完成/错误，LED7:4 为启动次数低四位。课程 IP 和 XDC 仅从实验一读取到临时目录，保留原版权，不作为开源组件分发。实验二自行实现同步采样控制模块替换课程 IP 中的组合锁存器。测试台只在加速仿真时覆盖内外层波特率，不修改板级默认值。
