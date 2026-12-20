`timescale 1ns/1ps
module tb_arm3_display_stress;
    reg clk=0, sdclk=0, pixel=0, reset=1, sdreset=1, flybk=1;
    integer phase;
    initial begin
        if (!$value$plusargs("WB_PHASE=%d",phase)) phase=0;
        #(phase);
        forever #11.904 clk=~clk;
    end
    always #3.968 sdclk=~sdclk;
    always #19.861 pixel=~pixel;
    reg req=0, wr=0, consume=0;
    reg [25:0] addr;
    reg [31:0] wdata;
    reg [3:0] sel;
    wire ack, err, cyc, stb, we, done, hold, vrq, vak, valid, ready;
    wire [23:2] ma;
    wire [3:0] msel;
    wire [2:0] cti;
    wire [31:0] mdata, rdata;
    wire [7:0] value;
    wire [15:0] dq;
    wire [12:0] sa;
    wire [1:0] ba, dqm;
    wire cs, ras, cas, wen;
    memc #(.ARM3_MODE(1)) dut(
        .clkcpu(clk),.rst_i(reset),.cpu_we(wr),.cpu_stb(req),.cpu_cyc(req),
        .cpu_err(err),.cpu_ack(ack),.cpu_address(addr),.cpu_sel(sel),.cpu_dout(rdata),
        .mem_addr_o(ma),.mem_stb_o(stb),.mem_cyc_o(cyc),.mem_we_o(we),
        .mem_sel_o(msel),.mem_cti_o(cti),.mem_dat_i(mdata),.mem_ack_i(done),
        .spvmd(1'b1),.flybk(flybk),.video_dma_hold_o(hold),
        .vidrq(vrq),.vidak(vak),.currq(1'b0),.sndrq(1'b0)
    );
    sdram #(.ARM3_MODE(1)) ctrl(
        .sd_clk(sdclk),.sd_rst(sdreset),.sd_dq(dq),.sd_addr(sa),.sd_ba(ba),
        .sd_dqm(dqm),.sd_cs_n(cs),.sd_ras_n(ras),.sd_cas_n(cas),.sd_we_n(wen),
        .sd_ready(ready),.wb_clk(clk),.wb_stb(stb),.wb_cyc(cyc),.wb_we(we),
        .wb_adr(ma),.wb_sel(msel),.wb_cti(cti),.wb_dat_i(wdata),
        .wb_dat_o(mdata),.wb_ack(done)
    );
    arm3_sdram_model chip(.sd_clk(sdclk),.dq(dq),.sa(sa),.ba(ba),
        .dqm(dqm),.cs(cs),.ras(ras),.cas(cas),.wen(wen));
    vidc_dmachannel #(.FIFO_SIZE(5),.IMMEDIATE_RESET(1)) video(
        .clkcpu(clk),.clkdev(pixel),.cedev(1'b1),.rst_cpu(reset|flybk),
        .rst_dev(reset|flybk),.ak(vak),.rq(vrq),.cpu_data(mdata),.stall(hold),
        .dev_ak(consume),.dev_data(value),.dev_valid(valid)
    );
    function automatic [7:0] pattern(input integer a);
        pattern=(a*37)^(a>>3)^(a>>8);
    endfunction
    function automatic [31:0] word_at(input integer a);
        word_at={pattern(a+3),pattern(a+2),pattern(a+1),pattern(a)};
    endfunction
    function automatic integer screen(input integer offset);
        screen='h1000+(('h7f0+offset)%2048);
    endfunction
    integer transferred=0, displayed=0, overlaps=0, checks=0;
    always @(posedge clk) if (!reset && vak) begin
        if (we || !vrq || video.VIDEO_FIFO.wr_full ||
            {ma,2'b00}!==screen(transferred) || mdata!==word_at(screen(transferred)))
            $fatal(1,"Video transfer %0d, address %h, data %h",transferred,{ma,2'b00},mdata);
        transferred=transferred+4;
        if(req) overlaps=overlaps+1;
    end
    task automatic access(input [25:0] a,input [3:0] mask,input [31:0] data);
        integer guard;
        begin
            @(negedge clk);
            addr=a; wr=|mask; sel=wr ? mask : 4'hf; req=1; wdata=data;
            guard=0;
            do begin
                @(posedge clk);
                guard=guard+1;
                if(err || guard>512) $fatal(1,"CPU access failed at %h",addr);
            end while(ack!==1'b1);
            if(!wr && rdata!==data)
                $fatal(1,"CPU read %h got %h expected %h",a,rdata,data);
            @(negedge clk); req=0; wr=0;
        end
    endtask
    reg [31:0] shadow[0:63];
    integer n, j, idx, x, line_no, stride, before_checks;
    reg [3:0] mask;
    reg [31:0] data;
    reg running=1;
    initial begin
        for(n=0;n<64;n=n+1) begin
            shadow[n]=word_at(n*4);
            {chip.mem[n*2+1],chip.mem[n*2]}=shadow[n];
        end
        for(n='h1000;n<'h1800;n=n+4)
            {chip.mem[n/2+1],chip.mem[n/2]}=word_at(n);
        repeat(5) @(negedge sdclk); sdreset=0;
        wait(ready);
        @(negedge clk); reset=0;
        access(26'h3600000+('h17f0>>2),15,0);
        access(26'h3620000+('h1000>>2),15,0);
        access(26'h3640000+('h17f0>>2),15,0);
        @(negedge clk); flybk=0;
        fork
            begin
                while(running) begin
                    idx=(checks*13)%64;
                    mask=(checks%5==4) ? 4'hf : (1<<(checks%4));
                    data=32'h5f73ac91*(checks+1);
                    access(26'h2000000+idx*4,0,shadow[idx]);
                    access(26'h2000000+idx*4,mask,data);
                    for(j=0;j<4;j=j+1) if(mask[j])
                        shadow[idx][8*j+:8]=data[8*j+:8];
                    access(26'h2000000+idx*4,0,shadow[idx]);
                    checks=checks+1;
                end
            end
            begin
                for(line_no=0;line_no<16;line_no=line_no+1) begin
                    before_checks=checks;
                    stride=line_no<8 ? 2 : 1;
                    repeat(160) @(posedge pixel);
                    for(x=0;x<640;x=x+1) begin
                        @(negedge pixel); consume=(x%stride==0);
                        @(posedge pixel); #1;
                        if(valid!==consume || (consume && value!==pattern(screen(displayed))))
                            $fatal(1,"Display byte %0d line %0d x %0d valid %b data %h",displayed,line_no,x,valid,value);
                        if(consume) displayed=displayed+1;
                    end
                    @(negedge pixel); consume=0;
                    if(checks==before_checks) $fatal(1,"CPU stalled through line %0d",line_no);
                end
                running=0;
            end
        join
        if(displayed!=7680 || overlaps==0 || transferred<displayed ||
           transferred-displayed>128 || chip.refreshes==0)
            $fatal(1,"Insufficient video wrap or CPU coverage");
        $display("PASS Mode 27/28 display stress phase=%0d bytes=%0d CPU read/write/read=%0d overlaps=%0d",phase,displayed,checks,overlaps);
        $finish;
    end
    initial begin #1000000; $fatal(1,"Display stress timeout"); end
endmodule
