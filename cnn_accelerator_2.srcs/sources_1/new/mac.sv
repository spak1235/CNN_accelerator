`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 05/26/2026 01:37:04 PM
// Design Name: 
// Module Name: mac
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


module mac(
    input clk, rst, clr, en,
    input signed [8:0] a,
    input signed [7:0] b,

    output reg signed [31:0] rout
    );

    (* use_dsp = "yes" *)
    wire signed [16:0] mul;

    assign mul = a*b;

    always@(posedge clk) begin
        if(rst||clr)
            rout <= 32'sd0;
        else if(en)
            rout <= rout + mul;
    end
endmodule
