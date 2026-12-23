`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 05/26/2026 07:57:20 PM
// Design Name: 
// Module Name: full_nn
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


module full_nn(
    input clk, rst,
    input inp_valid,

    output in_re,
    output [5:0] in_raddr,
    input [7:0] in_rdata,

    output reg signed [31:0] rout [9:0],
    output reg valid
    );

    localparam IDLE  = 3'b000;
    localparam CALC  = 3'b001;
    localparam FLUSH = 3'b010;
    localparam WRITE = 3'b011;
    localparam DONE  = 3'b100;

    reg [2:0] state;
    reg [3:0] out_idx;
    reg [5:0] feat_idx;
    reg mac_clr;
    reg mac_en;

    reg signed [7:0] bias_mem [9:0];

    initial begin
        $readmemh("bias_3.mem", bias_mem);
    end

    wire [8:0] w_base;
    wire [8:0] w_raddr;

    assign w_base = ({5'd0, out_idx} << 5) + ({5'd0, out_idx} << 4);
    assign w_raddr = w_base + {3'd0, feat_idx};

    assign in_re = (state == CALC);
    assign in_raddr = feat_idx;

    wire [7:0] w_rdata;

    rom_sync #(.DATA_WIDTH(8), .DEPTH(480), .MEM_FILE("full_nn_weight.mem")) weight_rom(clk, in_re, w_raddr, w_rdata);

    wire signed [8:0] in_ext;
    wire signed [31:0] acc;

    assign in_ext = {in_rdata[7], in_rdata};

    mac mac_unit(clk, rst, mac_clr, mac_en, in_ext, $signed(w_rdata), acc);

    integer j;

    always@(posedge clk) begin
        if(rst) begin
            state <= IDLE;
            out_idx <= 4'd0;
            feat_idx <= 6'd0;
            mac_clr <= 1'b1;
            mac_en <= 1'b0;
            valid <= 1'b0;
            for(j = 0; j < 10; j = j + 1)
                rout[j] <= 32'sd0;
        end
        else begin
            case(state)
                IDLE: begin
                    valid <= 1'b0;
                    mac_clr <= 1'b1;
                    mac_en <= 1'b0;
                    out_idx <= 4'd0;
                    feat_idx <= 6'd0;
                    if(inp_valid)
                        state <= CALC;
                end
                CALC: begin
                    mac_clr <= 1'b0;
                    mac_en <= 1'b1;
                    if(feat_idx < 6'd47)
                        feat_idx <= feat_idx + 1'b1;
                    else
                        state <= FLUSH;
                end
                FLUSH: begin
                    mac_en <= 1'b0;
                    state <= WRITE;
                end
                WRITE: begin
                    rout[out_idx] <= acc + bias_mem[out_idx];
                    mac_clr <= 1'b1;
                    mac_en <= 1'b0;
                    feat_idx <= 6'd0;
                    if(out_idx < 4'd9) begin
                        out_idx <= out_idx + 1'b1;
                        state <= CALC;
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
