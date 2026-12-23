`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 05/26/2026 08:15:50 PM
// Design Name: 
// Module Name: top_module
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


module top_module(
    input clk, rst,
    input img_we,
    input [9:0] img_waddr,
    input [7:0] img_wdata,
    input inp_valid,

    output signed [31:0] rout [9:0],
    output [3:0] digit,
    output valid
    );

    wire img_re;
    wire [9:0] img_raddr;
    wire [7:0] img_rdata;

    bram_sdp #(.DATA_WIDTH(8), .DEPTH(784), .ADDR_WIDTH(10)) img_bram(
        clk, img_we, img_waddr, img_wdata, img_re, img_raddr, img_rdata
    );

    wire b1_out_re;
    wire [7:0] b1_out_raddr;
    wire [23:0] b1_out_rdata;
    wire block1_valid;

    block_1 block_1(clk, rst, inp_valid, img_re, img_raddr, img_rdata, b1_out_re, b1_out_raddr, b1_out_rdata, block1_valid);

    wire b2_out_re;
    wire [5:0] b2_out_raddr;
    wire [7:0] b2_out_rdata;
    wire block2_valid;

    block_2 block_2(clk, rst, block1_valid, b1_out_re, b1_out_raddr, b1_out_rdata, b2_out_re, b2_out_raddr, b2_out_rdata, block2_valid);

    full_nn full_nn(clk, rst, block2_valid, b2_out_re, b2_out_raddr, b2_out_rdata, rout, valid);

    reg signed [31:0] max_val;
    reg [3:0] pred_digit;

    integer d;

    always @(*) begin

        max_val = rout[0];
        pred_digit = 4'd0;

        for(d = 1; d < 10; d = d + 1) begin
            if(rout[d] > max_val) begin
                max_val = rout[d];
                pred_digit = d[3:0];
            end
        end

    end

    assign digit = pred_digit;

endmodule
