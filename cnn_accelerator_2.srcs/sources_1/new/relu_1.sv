`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 05/26/2026 07:39:33 PM
// Design Name: 
// Module Name: relu_1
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


module relu_1(
    input clk, rst,
    input inp_valid,

    output in_re,
    output [5:0] in_raddr,
    input [7:0] in_rdata,

    output out_we,
    output [5:0] out_waddr,
    output [7:0] out_wdata,

    output reg valid
    );

    localparam IDLE  = 2'b00;
    localparam RUN   = 2'b01;
    localparam FLUSH = 2'b10;
    localparam DONE  = 2'b11;

    reg [1:0] state;
    reg [5:0] raddr;
    reg [5:0] waddr;
    reg wr_en;

    assign in_re = (state == RUN);
    assign in_raddr = raddr;

    assign out_we = wr_en;
    assign out_waddr = waddr;
    assign out_wdata = in_rdata[7] ? 8'd0 : in_rdata;

    always@(posedge clk) begin
        if(rst) begin
            valid <= 1'b0;
            state <= IDLE;
            raddr <= 6'd0;
            waddr <= 6'd0;
            wr_en <= 1'b0;
        end
        else begin
            case(state)
                IDLE: begin
                    raddr <= 6'd0;
                    waddr <= 6'd0;
                    wr_en <= 1'b0;
                    valid <= 1'b0;
                    if(inp_valid)
                        state <= RUN;
                end
                RUN: begin
                    wr_en <= 1'b1;
                    waddr <= raddr;
                    if(raddr < 6'd47)
                        raddr <= raddr + 1'b1;
                    else
                        state <= FLUSH;
                end
                FLUSH: begin
                    wr_en <= 1'b0;
                    state <= DONE;
                end
                DONE: begin
                    valid <= 1'b1;
                    state <= IDLE;
                end
            endcase
        end
    end
endmodule
