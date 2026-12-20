`timescale 1ns/1ps
module tb_memc_ram_tail;
    reg clk=0, reset=1, req=0, wr=0, beat=0, video=0;
    always #5 clk=~clk;
    reg [25:0] addr=0;
    reg [31:0] data=0;
    wire ack, err, cyc, stb, we, vak, burst;
    wire [23:2] ma;
    wire [31:0] value;
    memc #(.ARM3_MODE(1)) dut(
        .clkcpu(clk),.rst_i(reset),.cpu_we(wr),.cpu_stb(req),.cpu_cyc(req),
        .cpu_err(err),.cpu_ack(ack),.cpu_address(addr),.cpu_sel(4'hf),.cpu_dout(value),
        .mem_addr_o(ma),.mem_stb_o(stb),.mem_cyc_o(cyc),.mem_we_o(we),
        .mem_dat_i(data),.mem_ack_i(beat),.spvmd(1'b1),
        .flybk(1'b0),.vidrq(video),.vidak(vak),.video_burst_o(burst),
        .currq(1'b0),.sndrq(1'b0)
    );
    integer acks=0, grants=0, video_words=0;
    always @(posedge clk) if (!reset) begin
        if(ack) acks<=acks+1;
        if(burst) grants<=grants+1;
        if(vak) video_words<=video_words+1;
        if(err) $fatal(1,"Unexpected CPU abort");
    end
    task automatic start_read(input [25:0] a);
        begin
            @(negedge clk); addr=a; req=1; wr=0;
            wait(cyc && stb);
            @(negedge clk);
        end
    endtask
    task automatic send_word(input [31:0] d);
        begin
            data=d; beat=1;
            @(negedge clk); beat=0;
        end
    endtask
    integer i;
    initial begin
        repeat(5) @(negedge clk); reset=0;
        start_read(26'h2000088);
        req=0; send_word(32'hbad);
        repeat(3) @(negedge clk);
        if(ack || cyc || stb || acks!=0) $fatal(1,"Cancelled read retained ownership");

        start_read(26'h2000088);
        send_word(32'h12345678);
        if(ack!==1 || value!==32'h12345678) $fatal(1,"First word not delivered early");
        @(negedge clk); req=0; video=1;
        @(negedge clk); req=1; wr=1; addr=26'h2000100;
        for(i=1;i<=3;i=i+1) begin
            repeat(2) begin
                if(!cyc || !stb || we || ma!==22'h22 || vak || ack)
                    $fatal(1,"Read ownership lost before beat %0d",i+1);
                @(negedge clk);
            end
            send_word(32'habcd0000+i);
        end
        wait(dut.vid_load);
        @(negedge clk);
        for(i=0;i<4;i=i+1) begin
            if(we || ack || ma!==i) $fatal(1,"Bad video priority or address");
            send_word(i);
            if(i<3) @(negedge clk);
        end
        video=0;
        wait(we && stb && cyc);
        @(negedge clk);
        if(ma!==22'h40 || acks!=1 || grants!=1 || video_words!=4)
            $fatal(1,"Wrong write address, ACK or DMA count");
        send_word(0); req=0; wr=0;
        repeat(3) @(negedge clk);
        if(acks!=2) $fatal(1,"Missing or duplicate write ACK");
        @(negedge clk); req=1; addr=26'h200008c;
        @(negedge clk);
        if(ack!==1 || value!==32'habcd0001 || cyc)
            $fatal(1,"Buffered word after wrapped burst is wrong");
        @(negedge clk); req=0;
        start_read(26'h2000200);
        send_word(0); reset=1; req=0;
        repeat(3) @(negedge clk);
        if(ack || cyc || stb || dut.cache_valid) $fatal(1,"Read survived reset");
        $display("PASS RAM tail: cancellation, delayed beats, wrapped read, queued DMA/write, reset");
        $finish;
    end
    initial begin #20000; $fatal(1,"RAM tail timeout"); end
endmodule
