`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 12/23/2026
// Design Name: 
// Module Name: rom_sync
// Project Name: 
// Target Devices: 
// Tool Versions: 
// Description: Single-port synchronous Block ROM
// 
// Dependencies: 
// 
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////


module rom_sync #(
    parameter DATA_WIDTH = 8,
    parameter DEPTH = 480,
    parameter ADDR_WIDTH = $clog2(DEPTH),
    parameter MEM_FILE = ""
)(
    input clk,
    input re,
    input [ADDR_WIDTH-1:0] raddr,
    output reg [DATA_WIDTH-1:0] rdata
    );

    (* ram_style = "block" *)
    reg [DATA_WIDTH-1:0] mem [DEPTH-1:0];

    initial begin
        if(MEM_FILE != "")
            $readmemh(MEM_FILE, mem);
    end

    always@(posedge clk) begin
        if(re)
            rdata <= mem[raddr];
    end

endmodule
