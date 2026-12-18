`timescale 1ns/1ps
// Real MEMC, SDRAM controller and asynchronous VIDC DMA FIFO at the
// approximate 42/126/50 MHz clocks. The consumer models a 25 MHz 8-bpp
// display, including blanking and a video-only PLL reset mid-burst.
module tb_arm3_video_dma;
    reg cpu_clk=0, sd_clk=0, pix_clk=0;
    always #12 cpu_clk=~cpu_clk;
    always #4 sd_clk=~sd_clk;
    always #10 pix_clk=~pix_clk;
    reg rst=1, sd_rst=1, flybk=1, mode_reset=0;
    reg [1:0] flybk_sync=2'b11, mode_reset_sync=2'b11;
    always @(posedge cpu_clk) begin
        flybk_sync <= {flybk_sync[0],flybk};
        mode_reset_sync <= {mode_reset_sync[0],mode_reset};
    end
    wire flybk_cpu=flybk_sync[1];
    wire memc_flybk=flybk_cpu|mode_reset_sync[1];
    wire vid_hold;
    reg cyc=0, stb=0, we=0;
    reg [25:0] addr=0;
    wire cpu_ack,cpu_err,mem_cyc,mem_stb,mem_we,mem_ack;
    wire [23:2] mem_addr;
    wire [3:0] mem_sel;
    wire [2:0] mem_cti;
    wire [31:0] mem_data;
    wire vidrq, vidak, currq, curak, sndak;
    reg sndrq=0;
    memc #(.ARM3_MODE(1)) memc_dut(
        .clkcpu(cpu_clk),.rst_i(rst),.cpu_we(we),.cpu_stb(stb),.cpu_cyc(cyc),
        .cpu_err(cpu_err),.cpu_ack(cpu_ack),.cpu_address(addr),.cpu_sel(4'hf),
        .mem_addr_o(mem_addr),.mem_stb_o(mem_stb),.mem_cyc_o(mem_cyc),
        .mem_we_o(mem_we),.mem_sel_o(mem_sel),.mem_cti_o(mem_cti),
        .mem_dat_i(mem_data),.mem_ack_i(mem_ack),.spvmd(1'b1),
        .flybk(memc_flybk),.video_dma_hold_o(vid_hold),.vidrq(vidrq),.vidak(vidak),
        .currq(currq),.curak(curak),.sndrq(sndrq),.sndak(sndak)
    );
    wire ready;
    wire [15:0] dq;
    wire [12:0] sa;
    wire [1:0] ba,dqm;
    wire cs,ras,cas,wen;
    sdram #(.ARM3_MODE(1)) ctrl(
        .sd_clk(sd_clk),.sd_rst(sd_rst),.sd_dq(dq),.sd_addr(sa),
        .sd_ba(ba),.sd_dqm(dqm),.sd_cs_n(cs),.sd_ras_n(ras),
        .sd_cas_n(cas),.sd_we_n(wen),.sd_ready(ready),
        .wb_clk(cpu_clk),.wb_stb(mem_stb),.wb_cyc(mem_cyc),.wb_we(mem_we),
        .wb_adr(mem_addr),.wb_sel(mem_sel),.wb_cti(mem_cti),
        .wb_dat_i(32'h12345678),.wb_dat_o(mem_data),.wb_ack(mem_ack)
    );
    arm3_sdram_model chip(.sd_clk(sd_clk),.dq(dq),.sa(sa),.ba(ba),
        .dqm(dqm),.cs(cs),.ras(ras),.cas(cas),.wen(wen));
    reg ce=0;
    always @(posedge pix_clk) ce<=~ce;
    reg pixel_on=0;
    wire [7:0] pixel;
    wire pixel_valid;
    vidc_dmachannel #(.FIFO_SIZE(5),.IMMEDIATE_RESET(1)) video(
        .clkcpu(cpu_clk),.clkdev(pix_clk),.cedev(ce),
        .rst_cpu(rst|memc_flybk),.rst_dev(rst|flybk|mode_reset),
        .ak(vidak),.rq(vidrq),.cpu_data(mem_data),.stall(vid_hold),
        .dev_ak(pixel_on),.dev_data(pixel),.dev_valid(pixel_valid)
    );
    reg cursor_on=0;
    wire [7:0] cursor_byte;
    wire cursor_valid;
    vidc_dmachannel #(.FIFO_SIZE(2),.IMMEDIATE_RESET(1)) cursor(
        .clkcpu(cpu_clk),.clkdev(pix_clk),.cedev(ce),
        .rst_cpu(rst|memc_flybk),.rst_dev(rst|flybk|mode_reset),
        .ak(curak),.rq(currq),.cpu_data(mem_data),.stall(vid_hold),
        .dev_ak(cursor_on),.dev_data(cursor_byte),.dev_valid(cursor_valid)
    );
    function automatic [7:0] pattern(input integer a);
        pattern=(a^(a>>4)^(a>>8)^(a>>12))&255;
    endfunction
    task automatic reg_write(input [25:0] a);
        integer guard;
        begin
            @(negedge cpu_clk); addr=a; cyc=1; stb=1; we=1;
            guard=0;
            do begin
                @(posedge cpu_clk); guard++;
                if(guard>1000) $fatal(1,"MEMC register write timeout");
            end while(!cpu_ack);
            if(cpu_err) $fatal(1,"MEMC reg write error");
            @(negedge cpu_clk); cyc=0; stb=0; we=0;
            repeat(2) @(negedge cpu_clk);
        end
    endtask
    task automatic mode_buffer(input integer base);
        begin
            reg_write(26'h3600000+(base>>2));
            reg_write(26'h3620000+(base>>2));
            reg_write(26'h3640000+((base+4096-16)>>2));
        end
    endtask
    integer total_pixels=0;
    task automatic scan(input integer base,input integer n);
        integer b;
        begin
            @(negedge pix_clk); pixel_on=1;
            for(b=0;b<n;b++) begin
                do @(posedge pix_clk); while(!ce);
                #1;
                if(!pixel_valid) $fatal(1,"Video FIFO underrun at byte %0d, base %h",b,base);
                if(pixel!==pattern(base+b))
                    $fatal(1,"Video stream shifted at byte %0d base %h: got %02x expected %02x; ptr=%h",b,base,pixel,pattern(base+b),memc_dut.vid_address);
                total_pixels++;
            end
            @(negedge pix_clk); pixel_on=0;
        end
    endtask
    integer cpu_reads=0;
    reg compete=0;
    // A real MEMC CPU access on every available slot, in a different
    // memory area. Verify completion and relinquish STB after each ACK.
    task automatic cpu_traffic;
        integer n,guard;
        begin
            n=0;
            while(compete) begin
                @(negedge cpu_clk);
                if(compete) begin
                    addr=26'h2000000+((n%512)<<4); cyc=1; stb=1; we=0;
                    guard=0;
                    do begin @(posedge cpu_clk); guard++;
                        if(guard>1000) $fatal(1,"CPU starved by display");
                    end while(!cpu_ack);
                    if(cpu_err) $fatal(1,"CPU read error");
                    cpu_reads++; n++;
                    @(negedge cpu_clk); cyc=0; stb=0; we=0;
                    repeat(2) @(negedge cpu_clk);
                end
            end
        end
    endtask
    integer cursor_bytes=0,sound_words=0;
    task automatic cursor_scan(input integer base,input integer n);
        integer b;
        begin
            @(negedge pix_clk); cursor_on=1;
            for(b=0;b<n;b++) begin
                do @(posedge pix_clk); while(!ce);
                #1;
                if(!cursor_valid || cursor_byte!==pattern(base+b))
                    $fatal(1,"cursor DMA mismatch at byte %0d, got %h",b,cursor_byte);
                cursor_bytes++;
            end
            @(negedge pix_clk); cursor_on=0;
        end
    endtask
    task automatic sound_traffic;
        integer n,j,a;
        begin
            for(n=0;n<3;n++) begin
                repeat(40) @(negedge cpu_clk);
                sndrq=1;
                for(j=0;j<4;j++) begin
                    do @(posedge cpu_clk); while(!sndak);
                    a='h900+n*16+j*4;
                    if(mem_data!=={pattern(a+3),pattern(a+2),pattern(a+1),pattern(a)})
                        $fatal(1,"sound DMA mismatch during video scan");
                    sound_words++;
                end
                @(negedge cpu_clk); sndrq=0;
            end
        end
    endtask
    integer i;
    initial begin
        for(i=0;i<32768;i++) chip.mem[i]={pattern(i*2+1),pattern(i*2)};
        repeat(5) @(negedge sd_clk); sd_rst=0;
        wait(ready);
        @(negedge cpu_clk); rst=0;
        mode_buffer('h1000);
        reg_write(26'h3660000+('h800>>2)); // cursor initial pointer
        reg_write(26'h3680000+('h900>>2)); // sound start/end
        reg_write(26'h36a0000+('h9f0>>2));
        reg_write(26'h36c0000);
        reg_write(26'h36e0800);
        @(negedge cpu_clk); flybk=0;
        repeat(150) @(posedge cpu_clk);
        // Active 8bpp line with CPU competing for the real SDRAM bus.
        compete=1;
        fork
            cpu_traffic;
            sound_traffic;
            begin repeat(20) @(negedge pix_clk); cursor_scan('h800,8); end
            begin scan('h1000,640); compete=0; end
        join
        // At mode change the VIDC is reset while MEMC already owns a
        // burst. It must drain, then the new buffer must restart at Vinit.
        // FIFO consumption resumes briefly to guarantee a pending burst.
        @(negedge pix_clk); pixel_on=1;
        wait(memc_dut.vid_load && !vidak);
        @(negedge cpu_clk); mode_reset=1; pixel_on=0;
        mode_buffer('h3000);
        reg_write(26'h3660000+('ha00>>2));
        repeat(12) @(negedge cpu_clk);
        mode_reset=0;
        repeat(150) @(posedge cpu_clk);
        fork
            scan('h3000,640);
            cursor_scan('ha00,8);
        join
        // Short normal flyback during a pending burst: it ends before
        // SDRAM necessarily returned all four old words.
        @(negedge pix_clk); pixel_on=1;
        wait(memc_dut.vid_load && !vidak);
        @(negedge cpu_clk); flybk=1; pixel_on=0;
        repeat(5) @(negedge cpu_clk);
        flybk=0;
        repeat(150) @(posedge cpu_clk);
        scan('h3000,640);
        if(cpu_reads<10 || sound_words!=12 || cursor_bytes!=16)
            $fatal(1,"insufficient concurrent DMA coverage");
        $display("PASS video DMA: %0d ordered pixels, %0d competing CPU reads, %0d sound words, %0d cursor bytes, mode change and flyback restart",total_pixels,cpu_reads,sound_words,cursor_bytes);
        $finish;
    end
    initial begin #2000000; $fatal(1,"video test timeout"); end
endmodule
