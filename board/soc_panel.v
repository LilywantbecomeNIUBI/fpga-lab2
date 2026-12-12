// Remote platform virtual switches and keypad are sampled in the SoC domain.
// The rightmost logical digit uses bit 0 = segment a, high lights a segment.
module soc_panel(
    input wire clk,rst_n,input wire [7:0] buttons,input wire sw0,
    input wire [3:0] keys,input wire [7:0] led,
    output wire start,cpu,reset,output reg [7:0] segments
);
    (* ASYNC_REG="TRUE" *) reg [3:0] meta,stable;
    reg held;
    always @(posedge clk) begin
        if(!rst_n) begin meta<=0;stable<=0;held<=0; end
        else begin
            meta<={sw0,buttons[1],buttons[0],!(&keys)};
            stable<=meta;
            held<=|stable[1:0];
        end
    end
    assign start=(|stable[1:0]) && !held && !reset;
    assign reset=stable[2];
    assign cpu=stable[3];
    always @* begin
        if(led[7]) segments=8'h79;
        else if(led[6]) segments=8'h40;
        else case(led[3:0])
            0:segments=8'h3f;
            1:segments=8'h06;
            2:segments=8'h5b;
            3:segments=8'h4f;
            4:segments=8'h66;
            5:segments=8'h6d;
            6:segments=8'h7d;
            7:segments=8'h07;
            8:segments=8'h7f;
            9:segments=8'h6f;
            default:segments=0;
        endcase
    end
endmodule
