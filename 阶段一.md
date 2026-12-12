# 实验二 · 阶段① 平台与架构

需求以 [扩展实验 V1.2](扩展实验.md) 为准。先完成独立 4×4 Output Stationary 加速器，再接入通过独立验证的五级 RV32I + Zmmul CPU。当前可运行 Python 参考模型、通信检查与预算核算，尚无实验二加速器 RTL。

## 快速复现

从本目录的 PowerShell 执行。核心部分只用 Python 3.10+ 标准库。

```powershell
python gen.py --check
python -m unittest discover -s tests -v
python gemm.py examples/os4.json --out out/os4
python budget.py
python uart.py --verify examples/ego1_echo.hex
```

修改 [interface.json](interface.json) 后运行 `python gen.py`，提交三份生成文件。常量改变后要重新运行各项检查。接口语义见 [接口与预算](设计.md)。

有 Icarus Verilog 时可运行以下独立检查。

```powershell
iverilog -g2012 -Igenerated -o out/vector.vvp tests/vector_smoke.v
vvp out/vector.vvp
python sim_echo.py
```

第一项依赖上面的 out/os4，行为级检查有符号读入及行列顺序。第二项临时复制相邻实验一的顶层和 IP 仿真，结束后自动清理。原 IP 使用标识符 type，因此按 Verilog 2005 解析。它需要实验一目录，其他命令不依赖实验一。

## 远程 EGO1

2026-12-13 在[教学平台](http://education.nat100.top/frontend/#/userCenter/fpga)加载实验一 `ego1_uart_loopback_v3.bit`，100 MHz、230400 8N1，HEX 模式。每包 8 B，收到完整原样回显再发下一包。32 包共 256 B 匹配，已释放设备。第 17 包开始旧数据滚出，**网页只保留最近 128 B**。用 `python uart.py --hex` 生成 32 行，每行发送一次，在第 16、32 包后分别保存一整行回显，格式见 [实测记录](examples/ego1_echo.hex)。不要只在最后读取网页。

连接前和已连接时 pySerial 均只发现 COM5、COM6 两个蓝牙端口，未打开。网页未见原始串口桥接配置，现有环境未证实 Python 可直接访问远程 UART。当前可用 Python 生成 HEX，经网页传输，再离线核对。后续自动直连需平台提供应用侧串口映射或有文档的授权接口。实验一物理引脚承载平台封装，应用层接 remote_uart_rx/tx，不能混用。

```powershell
# 首次搭建串口环境时执行前两行。本机已安装到实验二的 .venv
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
.\.venv\Scripts\python.exe uart.py
.\.venv\Scripts\python.exe uart.py --loop
```

默认只枚举。--loop 是 128 B 软件回环。仅确认原始应用串口映射且已加载回显 bit 时用 `uart.py --port COM号`。实验一回显不解析实验二的 ACK/CRC，也未验证连续 256 B 突发或矩阵结果回传。

## 验证记录与下一步

- 2026-12-13，Python 3.10.11，13 项单测通过。覆盖全部 65,536 对 INT8 乘积、正负回绕、68 组矩阵、非法输入、接口冲突、CRC、超时、重试及网页记录。软件回环 128/128 B。
- MSVC /Zs 检查生成的 C 头通过。Icarus 行为级向量 16/16，实验一顶层 RTL 仿真回显 128/128 B。板上仅测试了实验一回显。未做实验二综合、布局布线、时序、推理或性能测量。
- 阶段②从有符号 PE 和 4×4 OS 阵列开始。用 out/os4、非方阵 examples/gemm.json 和随机向量逐元素检查，覆盖流水线填充、排空、尾块、复位和连续任务。再接 Bank 和 UART，集成仿真及实现检查通过后做独立矩阵上板验证。CPU 单独通过指令和流水线测试后再集成。

新增项目代码为本地编写。串口依赖 [pySerial 3.5](https://github.com/pyserial/pyserial)（BSD，pip 安装）。实验一及课程 IP 仅作本地参考、仿真输入和回显验证，未作为开源代码引入或再分发。
