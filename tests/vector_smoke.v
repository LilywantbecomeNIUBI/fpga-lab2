`include "soc.vh"
module test_vectors;
reg [7:0] a[0:15],b[0:15];
reg [31:0] c[0:15];
integer i,j,k,acc,x,y;
initial begin
 $readmemh("out/os4/A.mem",a);
 $readmemh("out/os4/B.mem",b);
 $readmemh("out/os4/C.mem",c);
 for (i=0;i<`SOC_PE_SIDE;i=i+1)
   for (j=0;j<`SOC_PE_SIDE;j=j+1) begin
     acc=0;
     for(k=0;k<4;k=k+1) begin
       x=$signed(a[4*i+k]); y=$signed(b[4*k+j]); acc=acc+x*y;
     end
     if(acc!==c[4*i+j]) $fatal(1,"mismatch");
   end
 $display("PASS 16/16 vector values, behavioral only");
end
endmodule
