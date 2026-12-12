`timescale 1ns/1ps
`include "soc.vh"
module tb #(parameter SIDE=`SOC_PE_SIDE, PACKED=0);
    reg clk=0, rst_n=0, start=0;
    reg [31:0] m,k,n;
    wire busy, done, error, c_we;
    wire [12*SIDE-1:0] a_addr, b_addr;
    reg [8*SIDE-1:0] a_data, b_data;
    wire [9:0] c_addr;
    wire [31:0] c_data, cycles, mac_count;
    reg [7:0] a [0:4095], b [0:4095];
    reg [31:0] golden [0:1023];
    reg [1023:0] written;
    integer file, lane, jobs=0, matched=0;
    integer words, elapsed, allowed, valid, t, expected_cycles, expected_mac;
    os_accel #(.SIDE(SIDE),.PACKED(PACKED)) dut (clk,rst_n,start,1'b0,1'b0,m,k,n,busy,done,error,
        a_addr,b_addr,a_data,b_data,c_we,c_addr,c_data,cycles,mac_count);
    always #5 clk = ~clk;
    always @(posedge clk) begin
        for (lane=0; lane<SIDE; lane=lane+1) begin
            a_data[8*lane+:8] <= a[a_addr[12*lane+:12]];
            b_data[8*lane+:8] <= b[b_addr[12*lane+:12]];
        end
    end

    task automatic load_job;
        integer i, r, col, compute_end, write_end;
        begin
            if ($fscanf(file,"%h %h %h %d",m,k,n,valid)!=4) $fatal(1,"job header");
            words=0;
            expected_mac=0;
            expected_cycles=3;
            if (valid) begin
                words=m*n;
                expected_mac=m*n*k;
                compute_end=3;
                write_end=0;
                for(r=0;r<m;r=r+SIDE) for(col=0;col<n;col=col+SIDE) begin
                    compute_end=compute_end+k+1+(PACKED ? SIDE+SIDE/2+3 : 2*SIDE);
                    if (compute_end<write_end) compute_end=write_end;
                    write_end=compute_end+((m-r<SIDE)?m-r:SIDE)*((n-col<SIDE)?n-col:SIDE);
                end
                expected_cycles=write_end;
                for(i=0;i<m*k;i=i+1)
                    if($fscanf(file,"%h",a[i])!=1) $fatal(1,"read A");
                for(i=0;i<k*n;i=i+1)
                    if($fscanf(file,"%h",b[i])!=1) $fatal(1,"read B");
                for(i=0;i<words;i=i+1)
                    if($fscanf(file,"%h",golden[i])!=1) $fatal(1,"read C");
            end
        end
    endtask

    task automatic launch;
        begin
            start=1;
            @(negedge clk);
            if (busy!==1 || done!==0 || error!==0) $fatal(1,"START handshake");
            // Writes to inputs during busy must not affect in-flight work.
            start=0;
            m=32'hffffffff; n=0; k=0;
        end
    endtask

    initial begin
        file=$fopen("vectors.txt","r");
        if (!file || $fscanf(file,"%d",allowed)!=1) $fatal(1,"open");
        repeat(3) @(negedge clk);
        rst_n=1;
        while (jobs<allowed) begin
            load_job();
            if (jobs==0) begin
                // Interrupt a real stream, then relaunch without a memory reset.
                launch();
                repeat(6) @(negedge clk);
                rst_n=0;
                @(negedge clk);
                if (busy!==0 || done!==0 || c_we!==0 || cycles!==0 || mac_count!==0)
                    $fatal(1,"reset");
                rst_n=1;
                m=4; k=4; n=4;
            end
            launch();
            elapsed=0;
            written=0;
            while (busy===1) begin
                if(c_we===1) begin
                    if (^c_addr===1'bx || c_addr>=words || written[c_addr])
                        $fatal(1,"job %d: duplicate or invalid addr %h",jobs,c_addr);
                    if(c_data!==golden[c_addr])
                        $fatal(1,"job %d addr %d got %h want %h",jobs,c_addr,c_data,golden[c_addr]);
                    written[c_addr]=1;
                    matched=matched+1;
                end else if(c_we!==0) $fatal(1,"unknown c_we");
                elapsed=elapsed+1;
                if(elapsed>expected_cycles) $fatal(1,"job %d timeout",jobs);
                start=(elapsed==2); // extra request during busy must be ignored
                @(negedge clk);
            end
            for(t=0;t<words;t=t+1)
                if(!written[t]) $fatal(1,"missing result");
            if (busy!==0 || done!==valid[0] || error===valid[0] || ^error===1'bx || c_we!==0)
                $fatal(1,"job %d final status",jobs);
            if(cycles!==expected_cycles || cycles!==elapsed || mac_count!==expected_mac)
                $fatal(1,"job %d cycles %d/%d mac %d/%d",jobs,cycles,expected_cycles,mac_count,expected_mac);
            if(jobs<2) $display("job %0d cycles %0d valid MACs %0d",jobs,cycles,mac_count);
            jobs=jobs+1;
        end
        @(negedge clk);
        if(done!==0 || error!==0) $fatal(1,"not a one-cycle pulse");
        $display("PASS SIDE=%0d jobs=%0d exact INT32 comparisons=%0d",SIDE,jobs,matched);
        $finish;
    end
endmodule
