# 阶段② · 五级 CPU 独立回归

[rv32_core.v](../../rtl/cpu/rv32_core.v) 是可单独编译的 Verilog-2001 核，无 DMA、MMIO 或阵列实例。只用仿真存储器验证。顶层名 rv32_core。

## 在实验二目录运行

```powershell
python tests/cpu/diff.py
python tests/cpu/run.py --upstream
python tests/cpu/software.py
```

需要 Python 3.10+ 和 Icarus Verilog 12（iverilog、vvp 在 PATH 中）。第一条无需交叉编译器。后两条使用 Zig 0.13.0 的汇编器、链接器和 objcopy，可用 --zig 指定可执行文件。只运行本地异常中断测试可用 `python tests/cpu/run.py`。若重建环境，以下命令可准备额外依赖。

```powershell
.\.venv\Scripts\python.exe -m pip install ziglang==0.13.0
git clone https://github.com/riscv-software-src/riscv-tests.git out/riscv-tests
git -C out/riscv-tests checkout 61d7d4863db26c864aeeb84c8381b614b762085e
```

汇编器选项为 generic_rv32+m+zicsr+zifencei，方便识别四条 MUL 指令。硬件无 DIV/REM，定向用例要求执行 DIV 触发非法指令异常。测试台使用 64 KiB 统一仿真内存，0xfffffff0 为状态出口，0xfffffff4 驱动外部中断，仅测试有效。编译及波形之外的程序中间文件均在临时目录。

## 已验证内容

| 入口 | 结果 |
|---|---|
| diff.py | 8 个固定种子，35,097 条 WB 事件，伪随机访存等待下逐条比对 PC、指令、rd 和数据，并读回所有测试数据字 |
| run.py --upstream | 42 个 rv32ui、4 个 rv32um 乘法测试、自写 trap.S 各跑零等待和伪随机等待，共 94/94 通过 |
| software.py | 独立汇编内核读取 examples/os4.json 和 examples/gemm.json，两种等待模式下逐字比对存储地址和 gemm.py 的 16、4 个期望结果 |

trap.S 覆盖 ECALL、EBREAK、非法编码、禁用的 DIV、地址错位的 LW/SH/JALR 共七次同步异常，另覆盖机器外部中断、CSR 操作及 MRET 恢复。随机差分专门构造相关指令、分支后错误路径非法指令、加载后立即使用、乘法和部分字节写。

软件 GEMM 用 LB、MUL、ADD 和 SW。A、B、C 仅占用模拟 DMEM，基址由 generated.soc 提供。可附加其他 JSON 路径，单例限 4096 MAC 和当前 DMEM 大小。4×4 样例从复位释放到出口写入的仿真计数为零等待 922 周期、伪随机等待 1464 周期。该计数含启动、循环和测试出口，不能作为板级速度或完整系统加速比。

## 接口与边界

- rst_n 同步低有效。RESET_PC 默认 0，TRAP_PC 默认 0x100，机器模式直达陷阱入口。x0 固定为零，其他通用寄存器上电值未定义，程序须先写后读。
- 默认 SYNC_IMEM=1。imem_addr 由 PC 寄存器驱动，imem_en 有效沿采样地址，一拍后提供指令，停顿时保持读出。转移冲刷流水中的取指响应，代价由 2 拍增至 3 拍。SYNC_IMEM=0 可接原组合读接口。测试脚本通过环境变量 SYNC_IMEM 编译对应参数并核对 +sync_imem，regress.py 自动覆盖两种模式。
- ID 前递同拍写回，并预先寄存 EX 前递选择与直接跳转目标。EX 优先前递 MEM，再前递 WB。load-use 插入一个气泡。乘法在 EX 锁存符号扩展操作数、乘积、选择高低字，额外占两拍。转移在 EX 冲刷 IF 与 ID。
- MEM 端 dmem_addr 始终字对齐。dmem_wstrb 为零表示读，非零按小端字节写。dmem_valid 与 dmem_ready 在上升沿同为 1 时事务完成并取 dmem_rdata。等待时保持请求，旧 WB 可完成。无总线错误输入。
- WB 的 trace_valid 指示提交，trace_rd=0 表示无通用寄存器写入。irq 为同步、高电平有效的外部机器中断，待存储停顿或当前乘法结束再响应。实现 mstatus、mie、mtvec、mscratch、mepc、mcause、mtval、mip 的必要字段以及只读 cycle、instret、mhartid 等。没有完整特权体系、MMU、定时器中断或多级权限。
- 未跑 rv32ui/ma_data.S，该用例需要透明完成错位访问，本核对错位地址产生陷阱。未跑 RV32M 除法余数、全套特权或架构认证。同步取指以仿真 RAM 验证，尚未集成物理指令 RAM 或 SoC。

## 来源

核心、仿真环境、启动宏、汇编内核与随机差分均为本项目编写。上游程序及标量宏仅在测试时从 [riscv-tests 固定版本](https://github.com/riscv-software-src/riscv-tests/tree/61d7d4863db26c864aeeb84c8381b614b762085e) 引用，版权归 The Regents of the University of California，遵循[上游三条款 BSD 许可文本](https://github.com/riscv-software-src/riscv-tests/blob/61d7d4863db26c864aeeb84c8381b614b762085e/LICENSE)。不在此目录分发上游测试源码或编译二进制。

依据 RISC-V 官方规范 [RV32I](https://docs.riscv.org/reference/isa/v20260120/unpriv/rv32.html)、[Zmmul](https://docs.riscv.org/reference/isa/v20260120/unpriv/m-st-ext.html)、[Zicsr](https://docs.riscv.org/reference/isa/v20260120/unpriv/zicsr.html) 和[机器模式](https://docs.riscv.org/reference/isa/v20260120/priv/machine.html)。
