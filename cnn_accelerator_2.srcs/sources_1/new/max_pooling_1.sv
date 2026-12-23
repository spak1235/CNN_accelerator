`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 05/26/2026 07:39:12 PM
// Design Name: 
// Module Name: max_pooling_1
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


module max_pooling_1(
    input clk, rst,
    input inp_valid,

    output in_re,
    output [7:0] in_raddr,
    input [7:0] in_rdata,

    output out_we,
    output [5:0] out_waddr,
    output [7:0] out_wdata,

    output reg valid
    );

    localparam IDLE  = 3'b000;
    localparam READ  = 3'b001;
    localparam FLUSH = 3'b010;
    localparam WRITE = 3'b011;
    localparam DONE  = 3'b100;

    reg [2:0] state;
    reg [1:0] ch;
    reg [1:0] op_row;
    reg [1:0] op_col;
    reg [1:0] sub;

    reg cap_en;
    reg [1:0] cap_sub;
    reg signed [7:0] max_val;

    assign in_re = (state == READ);
    assign in_raddr = {ch, op_row, sub[1], op_col, sub[0]};

    assign out_we = (state == WRITE);
    assign out_waddr = {ch, op_row, op_col};
    assign out_wdata = max_val;

    wire signed [7:0] d = in_rdata;

    always@(posedge clk) begin
        if(rst) begin
            state <= IDLE;
            ch <= 2'd0;
            op_row <= 2'd0;
            op_col <= 2'd0;
            sub <= 2'd0;
            cap_en <= 1'b0;
            cap_sub <= 2'd0;
            max_val <= 8'sd0;
            valid <= 1'b0;
        end
        else begin
            if(cap_en) begin
                if(cap_sub == 2'd0)
                    max_val <= d;
                else if(d > max_val)
                    max_val <= d;
            end

            case(state)
                IDLE: begin
                    valid <= 1'b0;
                    cap_en <= 1'b0;
                    ch <= 2'd0;
                    op_row <= 2'd0;
                    op_col <= 2'd0;
                    sub <= 2'd0;
                    if(inp_valid)
                        state <= READ;
                end
                READ: begin
                    cap_en <= 1'b1;
                    cap_sub <= sub;
                    if(sub < 2'd3)
                        sub <= sub + 1'b1;
                    else
                        state <= FLUSH;
                end
                FLUSH: begin
                    cap_en <= 1'b0;
                    state <= WRITE;
                end
                WRITE: begin
                    sub <= 2'd0;
                    if(op_col < 2'd3) begin
                        op_col <= op_col + 1'b1;
                        state <= READ;
                    end
                    else begin
                        op_col <= 2'd0;
                        if(op_row < 2'd3) begin
                            op_row <= op_row + 1'b1;
                            state <= READ;
                        end
                        else begin
                            op_row <= 2'd0;
                            if(ch < 2'd2) begin
                                ch <= ch + 1'b1;
                                state <= READ;
                            end
                            else begin
                                ch <= 2'd0;
                                state <= DONE;
                            end
                        end
                    end
                end
                DONE: begin
                    valid <= 1'b1;
                    state <= IDLE;
                end
                default: state <= IDLE;
            endcase
        end
    end

endmodule
