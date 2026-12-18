`timescale 1ns/1ps
// Test every physical cache word and every byte-enable mask against both
// the portable model and Intel's Cyclone V altsyncram simulation model.
module tb_arm3_data_ram;
    reg clk = 0;
    always #5 clk = ~clk;
    reg [9:0] raddr = 0, waddr = 0;
    reg [31:0] d = 0;
    reg we = 0;
    reg [3:0] byte_en = 0;
    wire [31:0] q;
    arm3_data_ram dut(.clk(clk), .raddr(raddr), .q(q), .waddr(waddr),
                      .d(d), .we(we), .byte_en(byte_en));
    function automatic [31:0] pattern(input integer n);
        pattern = 32'h6a29c4df ^ (32'h1020305 * n);
    endfunction
    task automatic write_word(input integer n, input [31:0] data, input [3:0] mask);
        @(negedge clk);
        waddr = n[9:0]; d = data; byte_en = mask; we = 1;
        @(posedge clk); #1;
    endtask
    integer n, b, checks = 0;
    reg [31:0] expected;
    initial begin
        for (n=0; n<1024; n=n+1) write_word(n,pattern(n),4'hf);
        for (n=0; n<1024; n=n+1) begin
            @(negedge clk); we = 0; raddr = n[9:0];
            @(posedge clk); #1;
            if (q !== pattern(n)) $fatal(1,"Initial read @%0d: %h expected %h",n,q,pattern(n));
            checks = checks + 1;
        end
        for (n=0; n<1024; n=n+1) write_word(n,~pattern(n),n[3:0]);
        for (n=0; n<1024; n=n+1) begin
            @(negedge clk); we = 0; raddr = n[9:0];
            expected = pattern(n);
            for (b=0;b<4;b=b+1) if (n[b]) expected[8*b+:8] = ~expected[8*b+:8];
            @(posedge clk); #1;
            if (q !== expected) $fatal(1,"Masked read @%0d: %h expected %h",n,q,expected);
            checks = checks + 1;
        end
        $display("PASS arm3_data_ram: %0d word checks, all 16 byte masks",checks);
        $finish;
    end
endmodule
