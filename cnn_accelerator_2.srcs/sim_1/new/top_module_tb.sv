`timescale 1ns / 1ps

module top_module_tb;

    // =====================================================
    // CLOCK + RESET
    // =====================================================

    reg clk;
    reg rst;
    reg inp_valid;
    wire [3:0] digit;

    initial begin
        clk = 1'b0;
        forever #5 clk = ~clk;
    end

    // =====================================================
    // IMAGE STREAM INPUT
    // =====================================================

    reg img_we;
    reg [9:0] img_waddr;
    reg [7:0] img_wdata;

    // =====================================================
    // OUTPUTS
    // =====================================================

    wire signed [31:0] rout [9:0];
    wire valid;

    // =====================================================
    // DUT
    // =====================================================

    top_module dut(
        .clk(clk),
        .rst(rst),
        .img_we(img_we),
        .img_waddr(img_waddr),
        .img_wdata(img_wdata),
        .inp_valid(inp_valid),
        .rout(rout),
        .valid(valid),
        .digit(digit)
    );

    // =====================================================
    // LOAD IMAGE
    // =====================================================

    integer i;
    integer row;
    integer col;

    reg [7:0] image_mem [783:0];

    initial begin

        $readmemh("mnist_image.mem", image_mem);

        rst = 1'b1;
        inp_valid = 1'b0;
        img_we = 1'b0;
        img_waddr = 10'd0;
        img_wdata = 8'd0;

        #20;

        rst = 1'b0;

        #10;

        for(i=0; i<784; i=i+1) begin
            @(negedge clk);
            img_we = 1'b1;
            img_waddr = i[9:0];
            img_wdata = image_mem[i];
        end

        @(negedge clk);
        img_we = 1'b0;
        img_waddr = 10'd0;
        img_wdata = 8'd0;

        @(negedge clk);
        inp_valid = 1'b1;

        @(negedge clk);
        inp_valid = 1'b0;

        repeat(50000) @(posedge clk);
        $display("ERROR: timeout waiting for valid");
        $finish;

    end

    // =====================================================
    // PRINT BLOCK 1 OUTPUTS
    // =====================================================

    always @(posedge dut.block1_valid) begin

        $display("=================================");
        $display("BLOCK 1 CONV 0");
        $display("=================================");

        for(row=0; row<24; row=row+1) begin
            for(col=0; col<24; col=col+1) begin
                $write("%0d ", $signed(dut.block_1.b1_conv_bram.mem[(row*24)+col][7:0]));
            end
            $write("\n");
        end

        $display("=================================");
        $display("BLOCK 1 CONV 1");
        $display("=================================");

        for(row=0; row<24; row=row+1) begin
            for(col=0; col<24; col=col+1) begin
                $write("%0d ", $signed(dut.block_1.b1_conv_bram.mem[(row*24)+col][15:8]));
            end
            $write("\n");
        end

        $display("=================================");
        $display("BLOCK 1 CONV 2");
        $display("=================================");

        for(row=0; row<24; row=row+1) begin
            for(col=0; col<24; col=col+1) begin
                $write("%0d ", $signed(dut.block_1.b1_conv_bram.mem[(row*24)+col][23:16]));
            end
            $write("\n");
        end

        $display("=================================");
        $display("BLOCK 1 POOL 0");
        $display("=================================");

        for(row=0; row<12; row=row+1) begin
            for(col=0; col<12; col=col+1) begin
                $write("%0d ", $signed(dut.block_1.b1_pool_bram.mem[(row*12)+col][7:0]));
            end
            $write("\n");
        end

        $display("=================================");
        $display("BLOCK 1 POOL 1");
        $display("=================================");

        for(row=0; row<12; row=row+1) begin
            for(col=0; col<12; col=col+1) begin
                $write("%0d ", $signed(dut.block_1.b1_pool_bram.mem[(row*12)+col][15:8]));
            end
            $write("\n");
        end

        $display("=================================");
        $display("BLOCK 1 POOL 2");
        $display("=================================");

        for(row=0; row<12; row=row+1) begin
            for(col=0; col<12; col=col+1) begin
                $write("%0d ", $signed(dut.block_1.b1_pool_bram.mem[(row*12)+col][23:16]));
            end
            $write("\n");
        end

        $display("=================================");
        $display("BLOCK 1 FILTER 0");
        $display("=================================");

        for(row=0; row<12; row=row+1) begin
            for(col=0; col<12; col=col+1) begin
                $write("%0d ", $signed(dut.block_1.b1_relu_bram.mem[(row*12)+col][7:0]));
            end
            $write("\n");
        end

        $display("=================================");
        $display("BLOCK 1 FILTER 1");
        $display("=================================");

        for(row=0; row<12; row=row+1) begin
            for(col=0; col<12; col=col+1) begin
                $write("%0d ", $signed(dut.block_1.b1_relu_bram.mem[(row*12)+col][15:8]));
            end
            $write("\n");
        end

        $display("=================================");
        $display("BLOCK 1 FILTER 2");
        $display("=================================");

        for(row=0; row<12; row=row+1) begin
            for(col=0; col<12; col=col+1) begin
                $write("%0d ", $signed(dut.block_1.b1_relu_bram.mem[(row*12)+col][23:16]));
            end
            $write("\n");
        end

    end

    // =====================================================
    // PRINT BLOCK 2 OUTPUTS
    // =====================================================

    always @(posedge dut.block2_valid) begin

        $display("=================================");
        $display("BLOCK 2 CONV 0");
        $display("=================================");

        for(row=0; row<8; row=row+1) begin
            for(col=0; col<8; col=col+1) begin
                $write("%0d ", $signed(dut.block_2.b2_conv_bram.mem[(row*8)+col]));
            end
            $write("\n");
        end

        $display("=================================");
        $display("BLOCK 2 CONV 1");
        $display("=================================");

        for(row=0; row<8; row=row+1) begin
            for(col=0; col<8; col=col+1) begin
                $write("%0d ", $signed(dut.block_2.b2_conv_bram.mem[64+(row*8)+col]));
            end
            $write("\n");
        end

        $display("=================================");
        $display("BLOCK 2 CONV 2");
        $display("=================================");

        for(row=0; row<8; row=row+1) begin
            for(col=0; col<8; col=col+1) begin
                $write("%0d ", $signed(dut.block_2.b2_conv_bram.mem[128+(row*8)+col]));
            end
            $write("\n");
        end

        $display("=================================");
        $display("BLOCK 2 POOL 0");
        $display("=================================");

        for(row=0; row<4; row=row+1) begin
            for(col=0; col<4; col=col+1) begin
                $write("%0d ", $signed(dut.block_2.b2_pool_bram.mem[(row*4)+col]));
            end
            $write("\n");
        end

        $display("=================================");
        $display("BLOCK 2 POOL 1");
        $display("=================================");

        for(row=0; row<4; row=row+1) begin
            for(col=0; col<4; col=col+1) begin
                $write("%0d ", $signed(dut.block_2.b2_pool_bram.mem[16+(row*4)+col]));
            end
            $write("\n");
        end

        $display("=================================");
        $display("BLOCK 2 POOL 2");
        $display("=================================");

        for(row=0; row<4; row=row+1) begin
            for(col=0; col<4; col=col+1) begin
                $write("%0d ", $signed(dut.block_2.b2_pool_bram.mem[32+(row*4)+col]));
            end
            $write("\n");
        end

        $display("=================================");
        $display("BLOCK 2 FILTER 0");
        $display("=================================");

        for(row=0; row<4; row=row+1) begin
            for(col=0; col<4; col=col+1) begin
                $write("%0d ", $signed(dut.block_2.b2_relu_bram.mem[(row*4)+col]));
            end
            $write("\n");
        end

        $display("=================================");
        $display("BLOCK 2 FILTER 1");
        $display("=================================");

        for(row=0; row<4; row=row+1) begin
            for(col=0; col<4; col=col+1) begin
                $write("%0d ", $signed(dut.block_2.b2_relu_bram.mem[16+(row*4)+col]));
            end
            $write("\n");
        end

        $display("=================================");
        $display("BLOCK 2 FILTER 2");
        $display("=================================");

        for(row=0; row<4; row=row+1) begin
            for(col=0; col<4; col=col+1) begin
                $write("%0d ", $signed(dut.block_2.b2_relu_bram.mem[32+(row*4)+col]));
            end
            $write("\n");
        end

    end

    // =====================================================
    // PRINT FINAL OUTPUT
    // =====================================================

    always @(posedge valid) begin

        $display("=================================");
        $display("FINAL FC OUTPUT");
        $display("=================================");

        for(i=0; i<10; i=i+1) begin
            $display("CLASS %0d = %0d", i, rout[i]);
        end

        $display("PREDICTED DIGIT = %0d", digit);
        $display("=================================");

        #20;
        $finish;

    end

endmodule
