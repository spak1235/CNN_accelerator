`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 05/26/2026 06:43:17 PM
// Design Name: 
// Module Name: conv_chunk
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


module conv_chunk(
    input clk, rst,
    input inp_valid,

    output in_re,
    output [7:0] in_raddr,
    input [23:0] in_rdata,

    output conv_we,
    output [7:0] conv_waddr,
    output [7:0] conv_wdata,

    output reg valid
    );

    localparam IDLE   = 2'b00;
    localparam STREAM = 2'b01;
    localparam DRAIN  = 2'b10;

    reg [1:0] state;

    reg [1:0] out_ch;
    reg [3:0] rd_r;
    reg [3:0] rd_c;
    reg [7:0] rd_addr;

    reg pix_valid;
    reg [3:0] pix_r;
    reg [3:0] pix_c;

    reg [5:0] op_addr;

    // 4 line buffers (packed 24b: {ch2, ch1, ch0})
    reg [23:0] lb0 [11:0];
    reg [23:0] lb1 [11:0];
    reg [23:0] lb2 [11:0];
    reg [23:0] lb3 [11:0];

    // weights and biases
    reg signed [7:0] w_0_0 [24:0];
    reg signed [7:0] w_0_1 [24:0];
    reg signed [7:0] w_0_2 [24:0];
    reg signed [7:0] w_1_0 [24:0];
    reg signed [7:0] w_1_1 [24:0];
    reg signed [7:0] w_1_2 [24:0];
    reg signed [7:0] w_2_0 [24:0];
    reg signed [7:0] w_2_1 [24:0];
    reg signed [7:0] w_2_2 [24:0];
    reg signed [7:0] bias_mem [2:0];

    initial begin
        $readmemh("weight_2_0_0.mem", w_0_0);
        $readmemh("weight_2_0_1.mem", w_0_1);
        $readmemh("weight_2_0_2.mem", w_0_2);
        $readmemh("weight_2_1_0.mem", w_1_0);
        $readmemh("weight_2_1_1.mem", w_1_1);
        $readmemh("weight_2_1_2.mem", w_1_2);
        $readmemh("weight_2_2_0.mem", w_2_0);
        $readmemh("weight_2_2_1.mem", w_2_1);
        $readmemh("weight_2_2_2.mem", w_2_2);
        $readmemh("bias_2.mem", bias_mem);
    end

    assign in_re = (state == STREAM);
    assign in_raddr = rd_addr;

    // select active output filter's 3 kernels
    reg signed [7:0] cur_w0 [24:0];
    reg signed [7:0] cur_w1 [24:0];
    reg signed [7:0] cur_w2 [24:0];

    integer k;

    always @(*) begin
        for(k = 0; k < 25; k = k + 1) begin
            case(out_ch)
                2'd0: begin
                    cur_w0[k] = w_0_0[k];
                    cur_w1[k] = w_0_1[k];
                    cur_w2[k] = w_0_2[k];
                end
                2'd1: begin
                    cur_w0[k] = w_1_0[k];
                    cur_w1[k] = w_1_1[k];
                    cur_w2[k] = w_1_2[k];
                end
                default: begin
                    cur_w0[k] = w_2_0[k];
                    cur_w1[k] = w_2_1[k];
                    cur_w2[k] = w_2_2[k];
                end
            endcase
        end
    end

    // 5 row pixels per input channel feeding the transposed DSP cascades
    wire [23:0] row_word [4:0];
    assign row_word[0] = lb3[pix_c];
    assign row_word[1] = lb2[pix_c];
    assign row_word[2] = lb1[pix_c];
    assign row_word[3] = lb0[pix_c];
    assign row_word[4] = in_rdata;

    // 3 input channels x 5 rows = 15 transposed 5-tap DSP48E1 cascades (75 DSPs)
    wire signed [21:0] rsum0 [4:0];
    wire signed [21:0] rsum1 [4:0];
    wire signed [21:0] rsum2 [4:0];

    genvar gr;
    generate
        for(gr = 0; gr < 5; gr = gr + 1) begin: dsp_row
            wire signed [8:0] px0 = {row_word[gr][7],  row_word[gr][7:0]};
            wire signed [8:0] px1 = {row_word[gr][15], row_word[gr][15:8]};
            wire signed [8:0] px2 = {row_word[gr][23], row_word[gr][23:16]};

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
                    p0_0 <= px0 * cur_w0[(gr*5)+0];
                    p0_1 <= p0_0 + (px0 * cur_w0[(gr*5)+1]);
                    p0_2 <= p0_1 + (px0 * cur_w0[(gr*5)+2]);
                    p0_3 <= p0_2 + (px0 * cur_w0[(gr*5)+3]);
                    p0_4 <= p0_3 + (px0 * cur_w0[(gr*5)+4]);

                    p1_0 <= px1 * cur_w1[(gr*5)+0];
                    p1_1 <= p1_0 + (px1 * cur_w1[(gr*5)+1]);
                    p1_2 <= p1_1 + (px1 * cur_w1[(gr*5)+2]);
                    p1_3 <= p1_2 + (px1 * cur_w1[(gr*5)+3]);
                    p1_4 <= p1_3 + (px1 * cur_w1[(gr*5)+4]);

                    p2_0 <= px2 * cur_w2[(gr*5)+0];
                    p2_1 <= p2_0 + (px2 * cur_w2[(gr*5)+1]);
                    p2_2 <= p2_1 + (px2 * cur_w2[(gr*5)+2]);
                    p2_3 <= p2_2 + (px2 * cur_w2[(gr*5)+3]);
                    p2_4 <= p2_3 + (px2 * cur_w2[(gr*5)+4]);
                end
            end

            assign rsum0[gr] = p0_4;
            assign rsum1[gr] = p1_4;
            assign rsum2[gr] = p2_4;
        end
    endgenerate

    // stage 0: DSP row sums ready
    reg s0_valid;
    reg [5:0] s0_addr;

    // stage 1: partial sums of the 5 DSP row sums (keeps adds in fast local CARRY4s)
    reg s1_valid;
    reg [5:0] s1_addr;
    (* use_dsp = "no" *) reg signed [21:0] acc0_a, acc0_b;
    (* use_dsp = "no" *) reg signed [21:0] acc1_a, acc1_b;
    (* use_dsp = "no" *) reg signed [21:0] acc2_a, acc2_b;

    // stage 2: per-channel sum
    reg s2_valid;
    reg [5:0] s2_addr;
    (* use_dsp = "no" *) reg signed [21:0] acc0;
    (* use_dsp = "no" *) reg signed [21:0] acc1;
    (* use_dsp = "no" *) reg signed [21:0] acc2;

    // stage 3: sum all 3 input channels
    reg s3_valid;
    reg [5:0] s3_addr;
    (* use_dsp = "no" *) reg signed [23:0] acc;

    wire signed [23:0] scaled;
    assign scaled = (acc>>>6) + bias_mem[out_ch];

    assign conv_we = s3_valid;
    assign conv_waddr = {out_ch, s3_addr};
    assign conv_wdata = (scaled > 24'sd127) ? 8'sd127 : ((scaled < -24'sd128) ? -8'sd128 : scaled[7:0]);

    always@(posedge clk) begin
        if(rst) begin
            state <= IDLE;
            out_ch <= 2'd0;
            rd_r <= 4'd0;
            rd_c <= 4'd0;
            rd_addr <= 8'd0;
            pix_valid <= 1'b0;
            pix_r <= 4'd0;
            pix_c <= 4'd0;
            op_addr <= 6'd0;
            s0_valid <= 1'b0;
            s0_addr <= 6'd0;
            s1_valid <= 1'b0;
            s1_addr <= 6'd0;
            s2_valid <= 1'b0;
            s2_addr <= 6'd0;
            s3_valid <= 1'b0;
            s3_addr <= 6'd0;
            acc0_a <= 22'sd0; acc0_b <= 22'sd0;
            acc1_a <= 22'sd0; acc1_b <= 22'sd0;
            acc2_a <= 22'sd0; acc2_b <= 22'sd0;
            acc0 <= 22'sd0;
            acc1 <= 22'sd0;
            acc2 <= 22'sd0;
            acc <= 24'sd0;
            valid <= 1'b0;
        end
        else begin
            valid <= 1'b0;

            case(state)
                IDLE: begin
                    pix_valid <= 1'b0;
                    out_ch <= 2'd0;
                    rd_r <= 4'd0;
                    rd_c <= 4'd0;
                    rd_addr <= 8'd0;
                    op_addr <= 6'd0;
                    if(inp_valid)
                        state <= STREAM;
                end
                STREAM: begin
                    pix_valid <= 1'b1;
                    pix_r <= rd_r;
                    pix_c <= rd_c;
                    if(rd_addr < 8'd143) begin
                        rd_addr <= rd_addr + 1'b1;
                        if(rd_c < 4'd11)
                            rd_c <= rd_c + 1'b1;
                        else begin
                            rd_c <= 4'd0;
                            rd_r <= rd_r + 1'b1;
                        end
                    end
                    else
                        state <= DRAIN;
                end
                DRAIN: begin
                    pix_valid <= 1'b0;
                    if(s3_valid && (s3_addr == 6'd63)) begin
                        if(out_ch < 2'd2) begin
                            out_ch <= out_ch + 1'b1;
                            rd_r <= 4'd0;
                            rd_c <= 4'd0;
                            rd_addr <= 8'd0;
                            op_addr <= 6'd0;
                            state <= STREAM;
                        end
                        else begin
                            out_ch <= 2'd0;
                            valid <= 1'b1;
                            state <= IDLE;
                        end
                    end
                end
                default: state <= IDLE;
            endcase

            // update line buffers and track valid output windows
            if(pix_valid) begin
                lb3[pix_c] <= lb2[pix_c];
                lb2[pix_c] <= lb1[pix_c];
                lb1[pix_c] <= lb0[pix_c];
                lb0[pix_c] <= in_rdata;

                if((pix_r >= 4'd4) && (pix_c >= 4'd4)) begin
                    s0_valid <= 1'b1;
                    s0_addr <= op_addr;
                    op_addr <= op_addr + 1'b1;
                end
                else
                    s0_valid <= 1'b0;
            end
            else
                s0_valid <= 1'b0;

            // stage 1: partial sums of the 5 DSP row sums per input channel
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

            // stage 2: sum per input channel
            s2_valid <= s1_valid;
            s2_addr <= s1_addr;
            if(s1_valid) begin
                acc0 <= acc0_a + acc0_b;
                acc1 <= acc1_a + acc1_b;
                acc2 <= acc2_a + acc2_b;
            end

            // stage 3: sum all 3 input channels
            s3_valid <= s2_valid;
            s3_addr <= s2_addr;
            if(s2_valid) begin
                acc <= acc0 + acc1 + acc2;
            end
        end
    end

endmodule
