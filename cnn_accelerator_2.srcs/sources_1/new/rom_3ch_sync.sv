`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 12/23/2026
// Design Name: 
// Module Name: rom_3ch_sync
// Project Name: 
// Target Devices: 
// Tool Versions: 
// Description: 3-kernel packed synchronous Block ROM (75x8)
// 
// Dependencies: 
// 
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////


module rom_3ch_sync #(
    parameter DATA_WIDTH = 8,
    parameter K_SIZE = 25,
    parameter DEPTH = 3 * K_SIZE,
    parameter ADDR_WIDTH = $clog2(DEPTH),
    parameter MEM_FILE_0 = "",
    parameter MEM_FILE_1 = "",
    parameter MEM_FILE_2 = ""
)(
    input clk,
    input re,
    input [ADDR_WIDTH-1:0] raddr,
    output reg [DATA_WIDTH-1:0] rdata
    );

    (* ram_style = "block" *)
    reg [DATA_WIDTH-1:0] mem [DEPTH-1:0];

    initial begin
        if(MEM_FILE_0 != "") $readmemh(MEM_FILE_0, mem, 0, K_SIZE-1);
        if(MEM_FILE_1 != "") $readmemh(MEM_FILE_1, mem, K_SIZE, (2*K_SIZE)-1);
        if(MEM_FILE_2 != "") $readmemh(MEM_FILE_2, mem, 2*K_SIZE, (3*K_SIZE)-1);
    end

    always@(posedge clk) begin
        if(re)
            rdata <= mem[raddr];
    end

endmodule
