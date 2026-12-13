// Five-stage, single-issue RV32I + Zmmul. The only outstanding transaction
// is in MEM. EX resolves all redirects and exceptions, before younger stores.
module rv32_core #(
    parameter SYNC_IMEM = 1,
    parameter [6:0] MAX4_OPCODE = 0,
    parameter [31:0] RESET_PC = 32'h00000000,
    parameter [31:0] TRAP_PC = 32'h00000100
) (
    input wire clk, rst_n, irq,
    output wire [31:0] imem_addr,
    output wire imem_en,
    input wire [31:0] imem_rdata,
    output wire dmem_valid,
    output wire [31:0] dmem_addr, dmem_wdata,
    output wire [3:0] dmem_wstrb,
    input wire dmem_ready,
    input wire [31:0] dmem_rdata,
    output wire trace_valid,
    output wire [31:0] trace_pc, trace_insn,
    output wire [4:0] trace_rd,
    output wire [31:0] trace_wdata
);
    localparam [6:0] OP=7'h33, IMM=7'h13, LOAD=7'h03, STORE=7'h23,
                     LUI=7'h37, AUIPC=7'h17, JAL=7'h6f, JALR=7'h67,
                     BRANCH=7'h63, MISC=7'h0f, SYSTEM=7'h73;

    // IF, ID, EX, MEM, WB pipeline registers
    reg [31:0] pc, if_pc;
    reg if_valid;
    reg dv, xv, mv, wv;
    reg [31:0] dpc, xpc, mpc, wpc, di, xi, mi, wi;
    reg [31:0] xa, xb, mresult, mstore, wresult;
    reg [4:0] mrd, wrd;
    reg mload, mwrite;
    reg [31:0] rf [0:31];
    assign imem_addr = pc;
    assign trace_valid = wv;
    assign trace_pc = wpc;
    assign trace_insn = wi;
    assign trace_rd = wrd;
    assign trace_wdata = (wrd != 0) ? wresult : 32'b0;

    // ID bypasses same-edge WB. x0 is never stored.
    wire [4:0] dr1=di[19:15], dr2=di[24:20];
    wire [31:0] da = dr1==0 ? 0 : wv && dr1==wrd ? wresult : rf[dr1];
    wire [31:0] db = dr2==0 ? 0 : wv && dr2==wrd ? wresult : rf[dr2];
    always @(posedge clk)
        if (rst_n && wv && wrd!=0) rf[wrd] <= wresult;

    wire [6:0] op=xi[6:0], f7=xi[31:25];
    wire [2:0] f3=xi[14:12];
    wire [4:0] rs1=xi[19:15], rs2=xi[24:20], rd=xi[11:7];
    wire d_uses1 = di[6:0]!=LUI && di[6:0]!=AUIPC && di[6:0]!=JAL;
    wire d_uses2 = di[6:0]==STORE || di[6:0]==BRANCH || di[6:0]==OP ||
                   (MAX4_OPCODE!=0 && di[6:0]==MAX4_OPCODE);
    wire load_use = dv && xv && op==LOAD && rd!=0 &&
                    ((d_uses1 && dr1==rd) || (d_uses2 && dr2==rd));

    // MEM: word-aligned address, little-endian byte enables, one transfer
    // per rising edge with valid && ready. Hold outputs throughout a wait.
    wire [4:0] shift={mresult[1:0],3'b000};
    wire [31:0] shifted = dmem_rdata >> shift;
    reg [31:0] mem_data;
    always @* begin
        case (mi[14:12])
            3'b000: mem_data={{24{shifted[7]}},shifted[7:0]};
            3'b001: mem_data={{16{shifted[15]}},shifted[15:0]};
            3'b100: mem_data={24'b0,shifted[7:0]};
            3'b101: mem_data={16'b0,shifted[15:0]};
            default: mem_data=dmem_rdata;
        endcase
    end
    assign dmem_valid = rst_n && mv && (mload || mwrite);
    assign dmem_addr = {mresult[31:2],2'b00};
    assign dmem_wdata = mstore << shift;
    assign dmem_wstrb = !(dmem_valid && mwrite) ? 4'b0000 :
                        mi[13:12]==0 ? (4'b0001 << mresult[1:0]) :
                        mi[13:12]==1 ? (4'b0011 << mresult[1:0]) : 4'b1111;
    wire mem_wait = dmem_valid && !dmem_ready;

    // Predict next MEM/WB matches in ID. A load-use bubble shifts
    // the producer to WB. The younger producer wins on a double hit.
    reg [1:0] fwd_a, fwd_b;
    wire [31:0] a = fwd_a[1] ? mresult : fwd_a[0] ? wresult : xa;
    wire [31:0] b = fwd_b[1] ? mresult : fwd_b[0] ? wresult : xb;
    wire [31:0] ii={{20{xi[31]}},xi[31:20]};
    wire [31:0] si={{20{xi[31]}},xi[31:25],xi[11:7]};
    wire [31:0] dbi={{19{di[31]}},di[31],di[7],di[30:25],di[11:8],1'b0};
    wire [31:0] dji={{11{di[31]}},di[31],di[19:12],di[20],di[30:21],1'b0};
    reg [31:0] direct_target;
    wire [31:0] ui={xi[31:12],12'b0};
    wire [31:0] rhs = op==IMM ? ii : b;
    wire [32:0] diff = {1'b0,a} - {1'b0,rhs};
    wire ltu = diff[32];
    wire lt = (a[31] ^ rhs[31]) ? a[31] : ltu;
    wire [1:0] addr_lo = a[1:0] + (op==STORE ? si[1:0] : ii[1:0]);
    wire [31:0] address = a + (op==STORE ? si : ii);
    wire misaligned = (f3[1:0]==2 && |addr_lo) ||
                      (f3[1:0]==1 && addr_lo[0]);

    // Multicycle Zmmul. Sign-extend each operand independently. Only the
    // low 64 bits are observable, including for unsigned x unsigned.
    reg [1:0] mul_step;
    reg signed [32:0] mul_a, mul_b;
    // Four independent DSP products, then one upper-word reduction.
    // Avoid a cascade of unregistered 33x33 partial products.
    wire signed [16:0] al={1'b0,mul_a[15:0]}, ah=mul_a[32:16];
    wire signed [16:0] bl={1'b0,mul_b[15:0]}, bh=mul_b[32:16];
    reg signed [33:0] ll,lh,hl,hh;
    reg [63:0] product;
    wire interrupt;
    wire multiply = op==OP && f7==1 && !f3[2];
    wire mul_wait = xv && multiply && mul_step!=3;
    always @(posedge clk) begin
        if (!rst_n) mul_step <= 0;
        else if (!mem_wait) begin
            if (!mul_wait || interrupt) mul_step <= 0;
            else if (mul_step==0) begin
                mul_a <= {a[31] && f3!=3,a};
                mul_b <= {b[31] && f3==1,b};
                mul_step <= 1;
            end else if(mul_step==1) begin
                ll<=al*bl;
                lh<=al*bh;
                hl<=ah*bl;
                hh<=ah*bh;
                mul_step <= 2;
            end else begin
                product[15:0]<=ll[15:0];
                product[63:16]<={hh[31:0],ll[31:16]} +
                    {{14{lh[33]}},lh} + {{14{hl[33]}},hl};
                mul_step <= 3;
            end
        end
    end

    // Machine-mode subset. A pending enabled external IRQ is taken before
    // the next EX instruction, never halfway through a data/multiply stall.
    reg mie_global, mpie, meie;
    reg [31:0] mtvec, mscratch, mepc, mcause, mtval;
    reg [63:0] cycles, retired;
    assign interrupt = xv && irq && meie && mie_global && mul_step==0;
    wire [11:0] csr=xi[31:20];
    wire [31:0] csr_src=f3[2] ? {27'b0,rs1} : a;
    wire csr_wr = f3[1:0]==1 || rs1!=0;
    reg [31:0] old_csr;
    reg csr_known;
    always @* begin
        csr_known = 1;
        case (csr)
            12'h300: old_csr={19'b0,2'b11,3'b0,mpie,3'b0,mie_global,3'b0};
            12'h301: old_csr=32'h40000100; // RV32I, no DIV
            12'h304: old_csr={20'b0,meie,11'b0};
            12'h305: old_csr=mtvec;
            12'h340: old_csr=mscratch;
            12'h341: old_csr=mepc;
            12'h342: old_csr=mcause;
            12'h343: old_csr=mtval;
            12'h344: old_csr={20'b0,irq,11'b0};
            12'hc00: old_csr=cycles[31:0];
            12'hc80: old_csr=cycles[63:32];
            12'hc02: old_csr=retired[31:0];
            12'hc82: old_csr=retired[63:32];
            12'hf14: old_csr=0;
            default: begin old_csr=0; csr_known=0; end
        endcase
    end
    wire [31:0] new_csr = f3[1:0]==1 ? csr_src :
                          f3[1:0]==2 ? old_csr | csr_src : old_csr & ~csr_src;
    // Decode the rounding constant in ID. The fused EX operation uses
    // wrapping INT32 arithmetic like the reference and the PPU.
    reg [31:0] round_half;
    wire [31:0] biased=a+b+round_half;
    wire [31:0] scaled=biased >> f7[4:0];
    reg [31:0] result, target, cause, bad_value;
    reg illegal, take, fault, reg_write, mret, csr_write;
    always @* begin
        result=0;
        target=direct_target;
        illegal=0;
        take=0;
        cause=0;
        bad_value=0;
        fault=0;
        mret=0;
        reg_write=1;
        csr_write=0;
        case (op)
            MAX4_OPCODE: begin
                // custom-0 R type, signed byte-wise max for four HWC channels.
                illegal=MAX4_OPCODE==0;
                case(f3)
                1: begin
                    illegal=MAX4_OPCODE==0 || |f7[6:5];
                    result=biased[31] ? 0 : |scaled[31:7] ? 127 : scaled[6:0];
                end
                2: begin
                    illegal=MAX4_OPCODE==0 || f7!=0;
                    result={b[23:16],b[7:0],a[23:16],a[7:0]};
                end
                0: begin
                illegal=MAX4_OPCODE==0 || f7!=0;
                result[7:0]=$signed(a[7:0])>$signed(b[7:0]) ? a[7:0] : b[7:0];
                result[15:8]=$signed(a[15:8])>$signed(b[15:8]) ? a[15:8] : b[15:8];
                result[23:16]=$signed(a[23:16])>$signed(b[23:16]) ? a[23:16] : b[23:16];
                result[31:24]=$signed(a[31:24])>$signed(b[31:24]) ? a[31:24] : b[31:24];
                end
                default: illegal=1;
                endcase
            end
            LUI: result=ui;
            AUIPC: result=xpc+ui;
            JAL, JALR: begin
                target = op==JAL ? direct_target : {address[31:1],1'b0};
                result=xpc+4;
                take=1;
                illegal=op==JALR && f3!=0;
            end
            BRANCH: begin
                reg_write=0;
                case (f3)
                    0: take=a==b;
                    1: take=a!=b;
                    4: take=lt;
                    5: take=!lt;
                    6: take=ltu;
                    7: take=!ltu;
                    default: illegal=1;
                endcase
            end
            LOAD, STORE: begin
                result=address;
                reg_write=op==LOAD;
                illegal=f3>2 && !(op==LOAD && (f3==4 || f3==5));
                fault=misaligned;
                bad_value=address;
                cause=op==LOAD ? 4 : 6;
            end
            OP, IMM: begin
                if (multiply)
                    result = f3==0 ? product[31:0] : product[63:32];
                else begin
                    if (op==OP || f3==1 || f3==5)
                        illegal=f7!=0 && !(f7==7'h20 &&
                                            (f3==5 || (op==OP && f3==0)));
                    case (f3)
                        0: result=op==OP && xi[30] ? diff[31:0] : a+rhs;
                        1: result=a<<rhs[4:0];
                        2: result={31'b0,lt};
                        3: result={31'b0,ltu};
                        4: result=a^rhs;
                        5: begin
                            if (xi[30]) result=$signed(a)>>>rhs[4:0];
                            else result=a>>rhs[4:0];
                        end
                        6: result=a|rhs;
                        7: result=a&rhs;
                    endcase
                end
            end
            MISC: begin // FENCE: ordered in-order port. FENCE.I flushes IF/ID.
                reg_write=0;
                illegal=f3>1;
                take=f3==1;
                target=xpc+4;
            end
            SYSTEM: begin
                if (f3==0) begin
                    reg_write=0;
                    case (xi)
                        32'h00000073: begin fault=1; cause=11; end
                        32'h00100073: begin fault=1; cause=3; bad_value=xpc; end
                        32'h30200073: begin mret=1; take=1; target=mepc; end
                        default: illegal=1;
                    endcase
                end else begin
                    illegal=!csr_known || f3==4 || (csr_wr && csr[11:10]==3);
                    result=old_csr;
                    csr_write=csr_wr;
                end
            end
            default: illegal=1;
        endcase
        if (take && (op==JALR ? addr_lo[1] : target[1])) begin
            fault=1;
            cause=0;
            bad_value=target;
        end
        if (illegal) begin
            fault=1;
            cause=2;
            bad_value=xi;
        end
    end

    // Hold instruction BRAM output and matching PC across stalls.
    wire advance = !mem_wait && !mul_wait && !load_use;
    assign imem_en = rst_n && advance;
    wire trap=xv && !mem_wait && (interrupt || fault);
    wire accept=xv && !mem_wait && !mul_wait && !trap;
    always @(posedge clk) begin
        if (!rst_n) begin
            mie_global<=0;
            mpie<=0;
            meie<=0;
            mtvec<={TRAP_PC[31:2],2'b00};
            mscratch<=0;
            mepc<=0;
            mcause<=0;
            mtval<=0;
            cycles<=0;
            retired<=0;
        end else begin
            cycles<=cycles+1;
            if (trap) begin
                mepc<=xpc;
                mcause<=interrupt ? 32'h8000000b : cause;
                mtval<=interrupt ? 0 : bad_value;
                mpie<=mie_global;
                mie_global<=0;
            end else if (accept) begin
                // No instruction past EX can trap on this memory interface.
                retired<=retired+1;
                if (mret) begin
                    mie_global<=mpie;
                    mpie<=1;
                end else if (csr_write) begin
                    case (csr)
                        12'h300: begin mpie<=new_csr[7]; mie_global<=new_csr[3]; end
                        12'h304: meie<=new_csr[11];
                        12'h305: mtvec<={new_csr[31:2],2'b00};
                        12'h340: mscratch<=new_csr;
                        12'h341: mepc<={new_csr[31:2],2'b00};
                        12'h342: mcause<=new_csr;
                        12'h343: mtval<=new_csr;
                        default: ; // hard-wired WARL bits
                    endcase
                end
            end
        end
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            pc<=RESET_PC;
            if_valid<=0;
            dv<=0;
            xv<=0;
            mv<=0;
            wv<=0;
        end else begin
            // WB drains even on a stalled MEM. Save forwarded operands
            // in EX before the bypassed value disappears.
            wv<=mv && !mem_wait;
            wpc<=mpc;
            wi<=mi;
            wrd<=mrd;
            wresult<=mload ? mem_data : mresult;
            if (!mem_wait) begin
                mv<=accept;
                mpc<=xpc;
                mi<=xi;
                mrd<=reg_write ? rd : 5'd0;
                mresult<=result;
                mstore<=b;
                mload<=op==LOAD;
                mwrite<=op==STORE;
            end
            // On redirects the data may advance but all younger valid
            // bits are killed, including the pending synchronous read.
            if (advance) begin
                if_pc<=pc;
                dpc<=SYNC_IMEM ? if_pc : pc;
                di<=imem_rdata;
                xpc<=dpc;
                xi<=di;
                round_half <= (32'd1 << di[29:25]) >> 1;
                direct_target<=dpc + (di[6:0]==JAL ? dji : dbi);
                xa<=da;
                xb<=db;
                fwd_a<={xv && reg_write && rd!=0 && rd==dr1, mv && mrd!=0 && mrd==dr1};
                fwd_b<={xv && reg_write && rd!=0 && rd==dr2, mv && mrd!=0 && mrd==dr2};
            end else if (mem_wait || mul_wait) begin
                xa<=a;
                xb<=b;
                fwd_a<=0;
                fwd_b<=0;
            end
            if (trap || (xv && !mem_wait && take)) begin
                if_valid<=0;
                pc<=trap ? mtvec : target;
                dv<=0;
                xv<=0;
            end else if (advance) begin
                if_valid<=1;
                dv<=SYNC_IMEM ? if_valid : 1'b1;
                xv<=dv;
                pc<=pc+4;
            end else if (!mem_wait && !mul_wait) xv<=0;
        end
    end
endmodule
