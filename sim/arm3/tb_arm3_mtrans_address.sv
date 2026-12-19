`timescale 1ns/1ps
module tb_arm3_mtrans_address;
    reg [31:0] base;
    reg [4:0] offset_words;
    wire [31:0] address;
    reg [31:0] expected;
    integer count, i, checks=0;
    arm3_mtrans_address dut(.i_base(base),.i_offset_words(offset_words),.o_address(address));
    task check(input [31:0] b, input integer n);
        begin
            base=b;
            offset_words=1-n;
            expected=b-(n*4)+32'd4;
            #1;
            if(address!==expected)
                $fatal(1,"MTRANS DA base=%h count=%d expected=%h got=%h",base,n,expected,address);
            checks=checks+1;
        end
    endtask
    initial begin
        for(count=0;count<=16;count=count+1) begin
            for(i=0;i<128;i=i+1) begin
                check(i,count);
                check(32'hffffffff-i,count);
                check(32'h03ffffc0+i,count);
                check($random,count);
            end
        end
        $display("PASS MTRANS DA address: %0d comparisons, every register count, alignment and wraparound",checks);
        $finish;
    end
endmodule
