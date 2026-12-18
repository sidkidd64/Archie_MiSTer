`timescale 1ns/1ps
// Direct MEMC register and sound DMA regression, independent of CPU timing.
module tb_memc_sound;
    reg clk=0; always #5 clk=~clk;
    reg rst=1, cyc=0, stb=0, we=0;
    reg [25:0] addr=0;
    reg sndrq=0, allow_ack=1;
    wire cpu_ack, cpu_err, sndak, mem_cyc, mem_stb, sirq_n;
    wire [23:2] mem_addr;
    wire mem_ack=mem_cyc && mem_stb && allow_ack;
    memc #(.ARM3_MODE(1)) dut (
        .clkcpu(clk),.rst_i(rst),.cpu_we(we),.cpu_stb(stb),.cpu_cyc(cyc),
        .cpu_err(cpu_err),.cpu_ack(cpu_ack),.cpu_address(addr),.cpu_sel(4'hf),
        .mem_addr_o(mem_addr),.mem_stb_o(mem_stb),.mem_cyc_o(mem_cyc),
        .mem_dat_i(32'h12345678),.mem_ack_i(mem_ack),.spvmd(1'b1),
        .flybk(1'b1),.sndrq(sndrq),.sndak(sndak),.vidrq(1'b0),.currq(1'b0),.sirq_n(sirq_n)
    );
    integer words=0, local_acks=0;
    always @(posedge clk) if(!rst) begin
        if(cpu_ack && stb) local_acks <= local_acks+1;
        if(mem_cyc && !dut.snd_load) $fatal(1,"MEMC register access issued a dummy SDRAM request");
        if(sndak) begin
            if({mem_addr,2'b00} !== (words<4 ? 24'h000200+words*4 : 24'h000300+(words-4)*4))
                $fatal(1,"DMA pointer changed mid-burst: word %0d addr %h",words,mem_addr);
            words<=words+1;
            if(words==3 || words==7) sndrq<=0;
        end
    end
    task write_reg(input [25:0] a);
        integer old_acks,timeout;
        begin
            @(negedge clk); addr=a; cyc=1; stb=1; we=1;
            old_acks=local_acks; timeout=0;
            while(!cpu_ack && timeout<100) begin @(negedge clk); timeout++; end
            if(!cpu_ack || cpu_err) $fatal(1,"register %h did not acknowledge",a);
            // Hold the original STB through three more cycles: no double ACK.
            repeat(3) @(negedge clk);
            if(local_acks!=old_acks+1) $fatal(1,"nonunique local ACK");
            cyc=0; stb=0; we=0;
            repeat(2) @(negedge clk);
        end
    endtask
    initial begin
        repeat(5) @(negedge clk); rst=0;
        // Consecutive MEMC commands without unrelated SDRAM/ROM reads.
        write_reg(26'h3680080); // Sstart 0x200
        write_reg(26'h36a0084); // SendN 0x210
        write_reg(26'h36c0000); // Sptr: activates buffer
        write_reg(26'h36e0800); // enable sound DMA
        if(dut.snd_sptr!==19'h200 || dut.snd_endc!==19'h210 || sirq_n!==1'b0)
            $fatal(1,"initial pointer/end/IRQ state incorrect");
        write_reg(26'h36800c0); // queue second buffer 0x300
        write_reg(26'h36a00c4); // end 0x310
        if(sirq_n!==1'b1) $fatal(1,"queued buffer IRQ state incorrect");
        // Freeze an in-progress burst, then attempt a pointer swap. It must
        // wait for the full old burst, without writing the pointer early.
        @(negedge clk); allow_ack=0; sndrq=1;
        wait(dut.snd_load===1'b1);
        fork
            write_reg(26'h36c0000);
            begin
                repeat(6) @(negedge clk);
                if(cpu_ack || dut.snd_sptr!==19'h200)
                    $fatal(1,"Sptr accepted before DMA finished");
                allow_ack=1;
            end
        join
        if(words!=4 || dut.snd_sptr!==19'h300 || dut.snd_endc!==19'h310 || sirq_n!==1'b0)
            $fatal(1,"sound buffer switch incorrect");
        @(negedge clk); sndrq=1;
        wait(words==8);
        repeat(3) @(negedge clk);
        $display("PASS MEMC sound: %0d local writes, %0d ordered DMA words, safe buffer switch",local_acks,words);
        $finish;
    end
    initial begin #200000; $fatal(1,"global timeout"); end
endmodule
