`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 05/26/2026 07:31:22 PM
// Design Name: 
// Module Name: block_2
// Project Name: 
// Target Devices: 
// Tool Versions: 
// Description: 
// 
// Dependencies: 
// 
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////


module block_2(
    input clk, rst,
    input inp_valid,

    output in_re,
    output [7:0] in_raddr,
    input [23:0] in_rdata,

    input out_re,
    input [5:0] out_raddr,
    output [7:0] out_rdata,

    output valid
    );

    wire conv_we;
    wire [7:0] conv_waddr;
    wire [7:0] conv_wdata;
    wire conv_valid;

    wire pool_in_re;
    wire [7:0] pool_in_raddr;
    wire [7:0] pool_in_rdata;

    bram_sdp #(.DATA_WIDTH(8), .DEPTH(192), .ADDR_WIDTH(8)) b2_conv_bram(
        clk, conv_we, conv_waddr, conv_wdata, pool_in_re, pool_in_raddr, pool_in_rdata
    );

    wire pool_we;
    wire [5:0] pool_waddr;
    wire [7:0] pool_wdata;
    wire pool_valid;

    wire relu_in_re;
    wire [5:0] relu_in_raddr;
    wire [7:0] relu_in_rdata;

    bram_sdp #(.DATA_WIDTH(8), .DEPTH(48), .ADDR_WIDTH(6)) b2_pool_bram(
        clk, pool_we, pool_waddr, pool_wdata, relu_in_re, relu_in_raddr, relu_in_rdata
    );

    wire relu_we;
    wire [5:0] relu_waddr;
    wire [7:0] relu_wdata;

    bram_sdp #(.DATA_WIDTH(8), .DEPTH(48), .ADDR_WIDTH(6)) b2_relu_bram(
        clk, relu_we, relu_waddr, relu_wdata, out_re, out_raddr, out_rdata
    );

    conv_chunk conv_comp(clk, rst, inp_valid, in_re, in_raddr, in_rdata, conv_we, conv_waddr, conv_wdata, conv_valid);

    max_pooling_1 max_pool(clk, rst, conv_valid, pool_in_re, pool_in_raddr, pool_in_rdata, pool_we, pool_waddr, pool_wdata, pool_valid);

    relu_1 relu_inst(clk, rst, pool_valid, relu_in_re, relu_in_raddr, relu_in_rdata, relu_we, relu_waddr, relu_wdata, valid);

endmodule
