`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 05/26/2026 04:41:43 PM
// Design Name: 
// Module Name: max_pooling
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


module max_pooling(
    input clk, rst,
    input inp_valid,

    output in_re,
    output [9:0] in_raddr,
    input [23:0] in_rdata,

    output out_we,
    output [7:0] out_waddr,
    output [23:0] out_wdata,

    output reg valid
    );

    localparam IDLE  = 3'b000;
    localparam READ  = 3'b001;
    localparam FLUSH = 3'b010;
    localparam WRITE = 3'b011;
    localparam DONE  = 3'b100;

    reg [2:0] state;
    reg [3:0] op_row;
    reg [3:0] op_col;
    reg [7:0] op_addr;
    reg [1:0] sub;

    reg cap_en;
    reg [1:0] cap_sub;
    reg [23:0] max_val;

    wire [4:0] in_row;
    wire [4:0] in_col;

    assign in_row = {op_row, 1'b0} + {4'd0, sub[1]};
    assign in_col = {op_col, 1'b0} + {4'd0, sub[0]};
    assign in_re = (state == READ);
    assign in_raddr = ({5'd0, in_row} << 4) + ({5'd0, in_row} << 3) + {5'd0, in_col};

    assign out_we = (state == WRITE);
    assign out_waddr = op_addr;
    assign out_wdata = max_val;

    wire signed [7:0] d0 = in_rdata[7:0];
    wire signed [7:0] d1 = in_rdata[15:8];
    wire signed [7:0] d2 = in_rdata[23:16];

    wire signed [7:0] m0 = max_val[7:0];
    wire signed [7:0] m1 = max_val[15:8];
    wire signed [7:0] m2 = max_val[23:16];

    always@(posedge clk) begin
        if(rst) begin
            state <= IDLE;
            op_row <= 4'd0;
            op_col <= 4'd0;
            op_addr <= 8'd0;
            sub <= 2'd0;
            cap_en <= 1'b0;
            cap_sub <= 2'd0;
            max_val <= 24'd0;
            valid <= 1'b0;
        end
        else begin
            if(cap_en) begin
                if(cap_sub == 2'd0)
                    max_val <= in_rdata;
                else begin
                    max_val[7:0] <= (d0 > m0) ? d0 : m0;
                    max_val[15:8] <= (d1 > m1) ? d1 : m1;
                    max_val[23:16] <= (d2 > m2) ? d2 : m2;
                end
            end

            case(state)
                IDLE: begin
                    valid <= 1'b0;
                    cap_en <= 1'b0;
                    op_row <= 4'd0;
                    op_col <= 4'd0;
                    op_addr <= 8'd0;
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
                    if(op_addr < 8'd143) begin
                        op_addr <= op_addr + 1'b1;
                        if(op_col < 4'd11)
                            op_col <= op_col + 1'b1;
                        else begin
                            op_col <= 4'd0;
                            op_row <= op_row + 1'b1;
                        end
                        state <= READ;
                    end
                    else
                        state <= DONE;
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
