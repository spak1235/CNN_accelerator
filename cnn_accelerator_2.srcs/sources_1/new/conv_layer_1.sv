`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 05/26/2026 05:01:03 PM
// Design Name: 
// Module Name: conv_layer_1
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


module conv_layer_1(
    input clk, rst,
    input inp_valid,

    output img_re,
    output [9:0] img_raddr,
    input [7:0] img_rdata,

    output conv_we,
    output [9:0] conv_waddr,
    output [23:0] conv_wdata,

    output reg valid
    );

    localparam IDLE   = 2'b00;
    localparam STREAM = 2'b01;
    localparam DRAIN  = 2'b10;

    reg [1:0] state;

    reg [4:0] rd_r;
    reg [4:0] rd_c;
    reg [9:0] rd_addr;

    reg pix_valid;
    reg [4:0] pix_r;
    reg [4:0] pix_c;

    reg [9:0] op_addr;

    // 4 line buffers
    reg [7:0] lb0 [27:0];
    reg [7:0] lb1 [27:0];
    reg [7:0] lb2 [27:0];
    reg [7:0] lb3 [27:0];

    // weights and biases
    reg signed [7:0] w0 [24:0];
    reg signed [7:0] w1 [24:0];
    reg signed [7:0] w2 [24:0];
    reg signed [7:0] bias_mem [2:0];

    initial begin
        $readmemh("weight_1_0.mem", w0);
        $readmemh("weight_1_1.mem", w1);
        $readmemh("weight_1_2.mem", w2);
        $readmemh("bias_1.mem", bias_mem);
    end

    assign img_re = (state == STREAM);
    assign img_raddr = rd_addr;

    // 5 row pixels feeding the transposed DSP cascades
    wire signed [8:0] row_pix [4:0];
    assign row_pix[0] = {1'b0, lb3[pix_c]};
    assign row_pix[1] = {1'b0, lb2[pix_c]};
    assign row_pix[2] = {1'b0, lb1[pix_c]};
    assign row_pix[3] = {1'b0, lb0[pix_c]};
    assign row_pix[4] = {1'b0, img_rdata};

    // 3 filters x 5 rows = 15 transposed 5-tap DSP48E1 cascades (75 DSPs)
    wire signed [21:0] rsum0 [4:0];
    wire signed [21:0] rsum1 [4:0];
    wire signed [21:0] rsum2 [4:0];

    genvar gr;
    generate
        for(gr = 0; gr < 5; gr = gr + 1) begin: dsp_row
            (* use_dsp = "yes" *) reg signed [21:0] p0_0, p0_1, p0_2, p0_3, p0_4;
            (* use_dsp = "yes" *) reg signed [21:0] p1_0, p1_1, p1_2, p1_3, p1_4;
            (* use_dsp = "yes" *) reg signed [21:0] p2_0, p2_1, p2_2, p2_3, p2_4;

            always@(posedge clk) begin
                if(rst) begin
                    p0_0 <= 22'sd0; p0_1 <= 22'sd0; p0_2 <= 22'sd0; p0_3 <= 22'sd0; p0_4 <= 22'sd0;
                    p1_0 <= 22'sd0; p1_1 <= 22'sd0; p1_2 <= 22'sd0; p1_3 <= 22'sd0; p1_4 <= 22'sd0;
                    p2_0 <= 22'sd0; p2_1 <= 22'sd0; p2_2 <= 22'sd0; p2_3 <= 22'sd0; p2_4 <= 22'sd0;
                end
                else if(pix_valid) begin
                    p0_0 <= row_pix[gr] * w0[(gr*5)+0];
                    p0_1 <= p0_0 + (row_pix[gr] * w0[(gr*5)+1]);
                    p0_2 <= p0_1 + (row_pix[gr] * w0[(gr*5)+2]);
                    p0_3 <= p0_2 + (row_pix[gr] * w0[(gr*5)+3]);
                    p0_4 <= p0_3 + (row_pix[gr] * w0[(gr*5)+4]);

                    p1_0 <= row_pix[gr] * w1[(gr*5)+0];
                    p1_1 <= p1_0 + (row_pix[gr] * w1[(gr*5)+1]);
                    p1_2 <= p1_1 + (row_pix[gr] * w1[(gr*5)+2]);
                    p1_3 <= p1_2 + (row_pix[gr] * w1[(gr*5)+3]);
                    p1_4 <= p1_3 + (row_pix[gr] * w1[(gr*5)+4]);

                    p2_0 <= row_pix[gr] * w2[(gr*5)+0];
                    p2_1 <= p2_0 + (row_pix[gr] * w2[(gr*5)+1]);
                    p2_2 <= p2_1 + (row_pix[gr] * w2[(gr*5)+2]);
                    p2_3 <= p2_2 + (row_pix[gr] * w2[(gr*5)+3]);
                    p2_4 <= p2_3 + (row_pix[gr] * w2[(gr*5)+4]);
                end
            end

            assign rsum0[gr] = p0_4;
            assign rsum1[gr] = p1_4;
            assign rsum2[gr] = p2_4;
        end
    endgenerate

    // stage 0: DSP row sums ready
    reg s0_valid;
    reg [9:0] s0_addr;

    // stage 1: partial sums of the 5 DSP row sums (keeps adds in fast local CARRY4s)
    reg s1_valid;
    reg [9:0] s1_addr;
    (* use_dsp = "no" *) reg signed [21:0] acc0_a, acc0_b;
    (* use_dsp = "no" *) reg signed [21:0] acc1_a, acc1_b;
    (* use_dsp = "no" *) reg signed [21:0] acc2_a, acc2_b;

    // stage 2: final sum per filter
    reg s2_valid;
    reg [9:0] s2_addr;
    (* use_dsp = "no" *) reg signed [21:0] acc0;
    (* use_dsp = "no" *) reg signed [21:0] acc1;
    (* use_dsp = "no" *) reg signed [21:0] acc2;

    wire signed [21:0] scaled0;
    wire signed [21:0] scaled1;
    wire signed [21:0] scaled2;

    assign scaled0 = (acc0>>>6) + bias_mem[0];
    assign scaled1 = (acc1>>>6) + bias_mem[1];
    assign scaled2 = (acc2>>>6) + bias_mem[2];

    wire signed [7:0] out0;
    wire signed [7:0] out1;
    wire signed [7:0] out2;

    assign out0 = (scaled0 > 22'sd127) ? 8'sd127 : ((scaled0 < -22'sd128) ? -8'sd128 : scaled0[7:0]);
    assign out1 = (scaled1 > 22'sd127) ? 8'sd127 : ((scaled1 < -22'sd128) ? -8'sd128 : scaled1[7:0]);
    assign out2 = (scaled2 > 22'sd127) ? 8'sd127 : ((scaled2 < -22'sd128) ? -8'sd128 : scaled2[7:0]);

    assign conv_we = s2_valid;
    assign conv_waddr = s2_addr;
    assign conv_wdata = {out2, out1, out0};

    always@(posedge clk) begin
        if(rst) begin
            state <= IDLE;
            rd_r <= 5'd0;
            rd_c <= 5'd0;
            rd_addr <= 10'd0;
            pix_valid <= 1'b0;
            pix_r <= 5'd0;
            pix_c <= 5'd0;
            op_addr <= 10'd0;
            s0_valid <= 1'b0;
            s0_addr <= 10'd0;
            s1_valid <= 1'b0;
            s1_addr <= 10'd0;
            s2_valid <= 1'b0;
            s2_addr <= 10'd0;
            acc0_a <= 22'sd0; acc0_b <= 22'sd0;
            acc1_a <= 22'sd0; acc1_b <= 22'sd0;
            acc2_a <= 22'sd0; acc2_b <= 22'sd0;
            acc0 <= 22'sd0;
            acc1 <= 22'sd0;
            acc2 <= 22'sd0;
            valid <= 1'b0;
        end
        else begin
            valid <= 1'b0;

            case(state)
                IDLE: begin
                    pix_valid <= 1'b0;
                    rd_r <= 5'd0;
                    rd_c <= 5'd0;
                    rd_addr <= 10'd0;
                    op_addr <= 10'd0;
                    if(inp_valid)
                        state <= STREAM;
                end
                STREAM: begin
                    pix_valid <= 1'b1;
                    pix_r <= rd_r;
                    pix_c <= rd_c;
                    if(rd_addr < 10'd783) begin
                        rd_addr <= rd_addr + 1'b1;
                        if(rd_c < 5'd27)
                            rd_c <= rd_c + 1'b1;
                        else begin
                            rd_c <= 5'd0;
                            rd_r <= rd_r + 1'b1;
                        end
                    end
                    else
                        state <= DRAIN;
                end
                DRAIN: begin
                    pix_valid <= 1'b0;
                    if(s2_valid && (s2_addr == 10'd575)) begin
                        valid <= 1'b1;
                        state <= IDLE;
                    end
                end
                default: state <= IDLE;
            endcase

            // update line buffers and track valid output windows
            if(pix_valid) begin
                lb3[pix_c] <= lb2[pix_c];
                lb2[pix_c] <= lb1[pix_c];
                lb1[pix_c] <= lb0[pix_c];
                lb0[pix_c] <= img_rdata;

                if((pix_r >= 5'd4) && (pix_c >= 5'd4)) begin
                    s0_valid <= 1'b1;
                    s0_addr <= op_addr;
                    op_addr <= op_addr + 1'b1;
                end
                else
                    s0_valid <= 1'b0;
            end
            else
                s0_valid <= 1'b0;

            // stage 1: partial sums of the 5 DSP row sums per filter
            s1_valid <= s0_valid;
            s1_addr <= s0_addr;
            if(s0_valid) begin
                acc0_a <= rsum0[0] + rsum0[1];
                acc0_b <= rsum0[2] + rsum0[3] + rsum0[4];
                acc1_a <= rsum1[0] + rsum1[1];
                acc1_b <= rsum1[2] + rsum1[3] + rsum1[4];
                acc2_a <= rsum2[0] + rsum2[1];
                acc2_b <= rsum2[2] + rsum2[3] + rsum2[4];
            end

            // stage 2: final sum per filter
            s2_valid <= s1_valid;
            s2_addr <= s1_addr;
            if(s1_valid) begin
                acc0 <= acc0_a + acc0_b;
                acc1 <= acc1_a + acc1_b;
                acc2 <= acc2_a + acc2_b;
            end
        end
    end
endmodule
