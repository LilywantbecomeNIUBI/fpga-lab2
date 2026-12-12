// Testbench-only unified memory. 0xfffffff0 and 0xfffffff4 are test exits
// and IRQ control, never synthesized into the core or SoC.
`timescale 1ns/1ps
module tb_cpu #(parameter SYNC=1, CUSTOM=0);
    reg clk=0, rst_n=0, irq=0;
    always #5 clk=~clk;
    reg [31:0] mem[0:16383];
    wire [31:0] pc, addr, wdata, tpc, tinsn, twdata;
    wire [3:0] we;
    wire [4:0] trd;
    wire valid, retire;
    reg [15:0] lfsr=16'h61b7;
    wire ready = $test$plusargs("fast") || (lfsr[1:0]==3);
    wire [31:0] dr = ready ? mem[addr[15:2]] : 32'bx;
    wire fetch;
    reg [31:0] imem_q;
    always @(posedge clk) if (fetch) imem_q <= mem[pc[15:2]];
    initial if (SYNC != $test$plusargs("sync_imem")) $fatal(1,"IMEM profile mismatch");
    rv32_core #(.SYNC_IMEM(SYNC),.MAX4_OPCODE(CUSTOM)) dut(.imem_en(fetch),.clk(clk),.rst_n(rst_n),.irq(irq),.imem_addr(pc),
                  .imem_rdata(SYNC ? imem_q : mem[pc[15:2]]),.dmem_valid(valid),.dmem_addr(addr),
                  .dmem_wdata(wdata),.dmem_wstrb(we),.dmem_ready(ready),
                  .dmem_rdata(dr),.trace_valid(retire),.trace_pc(tpc),
                  .trace_insn(tinsn),.trace_rd(trd),.trace_wdata(twdata));
    integer words, cycles=0, committed=0, waits=0, traps=0, lane;
    reg stalled=0;
    reg [67:0] request;
    initial begin
        if (!$value$plusargs("words=%d",words)) $fatal(1,"missing word count");
        $readmemh("program.hex",mem,0,words-1);
        repeat (4) @(negedge clk);
        rst_n=1;
    end
    always @(posedge clk) if (rst_n) begin
        cycles<=cycles+1;
        lfsr<={lfsr[14:0],lfsr[15]^lfsr[13]^lfsr[12]^lfsr[10]};
        if (cycles>200000) $fatal(1,"timeout pc=%h",pc);
        if (dut.trap) begin
            traps<=traps+1;
            if (!$test$plusargs("traps"))
                $fatal(1,"unexpected trap pc=%h insn=%h cause=%h",dut.xpc,dut.xi,dut.cause);
        end
        if (retire) begin
            committed<=committed+1;
            if ($test$plusargs("trace")) $display("T %08x %08x %02x %08x",tpc,tinsn,trd,twdata);
            if ((^tpc===1'bx) || (^tinsn===1'bx) || (^twdata===1'bx))
                $fatal(1,"undefined retirement pc=%h insn=%h rd=%h data=%h",tpc,tinsn,trd,twdata);
        end
        if (stalled && (!valid || request!=={addr,wdata,we}))
            $fatal(1,"request changed during wait");
        stalled<=valid && !ready;
        if (valid && !ready) begin
            waits<=waits+1;
            request<={addr,wdata,we};
        end
        if (valid && ready) begin
            if ((^addr===1'bx) || (^we===1'bx) || addr[1:0]!=0)
                $fatal(1,"bad transfer addr=%h we=%b",addr,we);
            if (addr==32'hfffffff0 && we==15) begin
                if (wdata!==1) $fatal(1,"tohost=%h test=%d",wdata,(wdata-3)>>1);
                $display("PASS cycles=%0d retired_before_exit=%0d waits=%0d traps=%0d",cycles,committed+retire,waits,traps);
                $finish;
            end else if (addr==32'hfffffff4 && we==15)
                irq<=wdata[0];
            else if (addr[31:16]!=0)
                $fatal(1,"invalid address %h",addr);
            else begin
                if ($test$plusargs("gemm") && we!=0) begin
                    if (we!=15) $fatal(1,"partial result store");
                    $display("C %08x %08x",addr,wdata);
                end
                for (lane=0;lane<4;lane=lane+1)
                    if (we[lane]) mem[addr[15:2]][8*lane+:8]<=wdata[8*lane+:8];
            end
        end
    end
endmodule
