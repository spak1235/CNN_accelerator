`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 12/23/2026
// Design Name: 
// Module Name: bram_sdp
// Project Name: 
// Target Devices: 
// Tool Versions: 
// Description: Simple dual-port synchronous Block RAM
// 
// Dependencies: 
// 
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////


module bram_sdp #(
    parameter DATA_WIDTH = 8,
    parameter DEPTH = 784,
    parameter ADDR_WIDTH = $clog2(DEPTH)
)(
    input clk,
    input we,
    input [ADDR_WIDTH-1:0] waddr,
    input [DATA_WIDTH-1:0] wdata,
    input re,
    input [ADDR_WIDTH-1:0] raddr,
    output reg [DATA_WIDTH-1:0] rdata
    );

    (* ram_style = "block" *)
    reg [DATA_WIDTH-1:0] mem [DEPTH-1:0];

    always@(posedge clk) begin
        if(we)
            mem[waddr] <= wdata;
    end

    always@(posedge clk) begin
        if(re)
            rdata <= mem[raddr];
    end

endmodule
