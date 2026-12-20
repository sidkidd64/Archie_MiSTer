`timescale 1ns/1ps
module tb_arm3_core #(parameter REAL_SDRAM=0);
    reg clk=0;
    integer wb_phase;
    initial begin
        if (!$value$plusargs("WB_PHASE=%d",wb_phase)) wb_phase=0;
        #(wb_phase);
        forever #(REAL_SDRAM ? 12 : 5) clk=~clk;
    end
    reg reset=1;
    reg flybk=1, vidrq=0, sndrq=0;
    reg full_frame;
    reg frame_start=0, frame_end=0;
    wire video_hold, display_req;
    integer video_mode=0, dma_grants=0, pixels_read=0;
    wire vidak, sndak, video_burst;
    integer video_words=0, sound_words=0;
    wire [31:0] adr, cpu_wdata, cpu_rdata, mem_rdata;
    wire [3:0] sel, mem_sel;
    wire cyc, stb, we, ack, err, spvmd, overlay;
    wire [23:2] mem_addr;
    wire mem_cyc, mem_stb, mem_we;
    wire [2:0] mem_cti;
    wire mem_ack;
    reg simple_ack=0;
    a23_core #(.ARM3_MODE(1)) cpu (
        .i_clk(clk),.i_reset(reset),.i_irq(1'b0),.i_firq(1'b0),
        .i_rom_overlay(overlay),.i_video_burst(video_burst),.i_system_rdy(!reset),
        .o_wb_adr(adr),.o_wb_sel(sel),.o_wb_we(we),.i_wb_dat(cpu_rdata),
        .o_wb_dat(cpu_wdata),.o_wb_cyc(cyc),.o_wb_stb(stb),
        .i_wb_ack(ack),.i_wb_err(err),.o_wb_tga(spvmd)
    );
    integer mtrans_da_checks=0, mtrans_da_cached=0, mtrans_da_uncached=0;
    always @(negedge clk)
        if (!reset && !cpu.fetch_stall && cpu.u_execute.execute &&
            cpu.u_execute.i_address_sel==4'd6) begin
            if (cpu.u_execute.o_address_nxt !== cpu.u_execute.alu_out + 32'd4)
                $fatal(1,"MTRANS DA address mismatch next=%h legacy=%h",cpu.u_execute.o_address_nxt,cpu.u_execute.alu_out+32'd4);
            if (cpu.u_execute.o_address_nxt !== 32'h178 || cpu.u_execute.alu_out !== 32'h174)
                $fatal(1,"MTRANS DA first address/base writeback mismatch");
            if (cpu.cache_enable) mtrans_da_cached=mtrans_da_cached+1;
            else mtrans_da_uncached=mtrans_da_uncached+1;
            mtrans_da_checks=mtrans_da_checks+1;
        end
    memc #(.ARM3_MODE(1),.INITIAL_SCREEN_BASE(19'h1000),.INITIAL_SCREEN_SIZE(19'hff0)) memc_dut (
        .clkcpu(clk),.rst_i(reset),.rom_overlay_o(overlay),
        .cpu_we(we),.cpu_stb(stb),.cpu_cyc(cyc),.cpu_err(err),.cpu_ack(ack),
        .cpu_dout(cpu_rdata),.cpu_address(adr[25:0]),.cpu_sel(sel),.spvmd(spvmd),
        .mem_addr_o(mem_addr),.mem_stb_o(mem_stb),.mem_cyc_o(mem_cyc),
        .mem_we_o(mem_we),.mem_sel_o(mem_sel),.mem_dat_i(mem_rdata),.mem_ack_i(mem_ack),
        .mem_cti_o(mem_cti),.flybk(flybk),.video_burst_o(video_burst),.sndrq(sndrq),.sndak(sndak),.vidrq(vidrq|display_req),
        .video_dma_hold_o(video_hold),.vidak(vidak),.currq(1'b0)
    );
    reg [31:0] rom[0:255], ram[0:255];
    reg [31:0] mdata=0;
    wire ram_ready;
    wire [31:0] result64, result65, result66;
    generate if(REAL_SDRAM) begin: physical_backend
        reg pix=0, ce=0;
        integer x=0, y=0, stride;
        reg drawing=0;
        wire take_byte=drawing && (!full_frame || y>=45) && x<640 && (x%stride)==0;
        wire [7:0] pixel;
        wire pixel_valid;
        vidc_dmachannel #(.FIFO_SIZE(5),.IMMEDIATE_RESET(1)) video(
            .clkcpu(clk),.clkdev(pix),.cedev(ce),
            .rst_cpu(reset|flybk|(video_mode==0)),.rst_dev(reset|flybk|(video_mode==0)),
            .ak(vidak),.rq(display_req),.cpu_data(mem_rdata),.stall(video_hold),
            .dev_ak(take_byte),.dev_data(pixel),.dev_valid(pixel_valid)
        );
        initial begin
            wait(!reset);
            case (video_mode)
                0,28: stride=1;
                25: stride=8;
                27: stride=2;
                default: $fatal(1,"Unsupported VIDEO_MODE");
            endcase
            if(video_mode!=0) begin
                if(full_frame) wait(frame_start);
                else begin
                    if (!$value$plusargs("VIDEO_X=%d",x)) x=0;
                    if(x<0 || x>=800) $fatal(1,"Invalid VIDEO_X");
                    @(negedge clk); flybk=0;
                    repeat(155) @(posedge clk);
                end
                @(negedge pix); drawing=1;
            end
        end
        always #10.010 pix=~pix;
        always @(posedge pix) begin
            ce<=~ce;
            if(ce && drawing) begin
                if(full_frame && x==799) begin
                    y<=y==524 ? 0 : y+1;
                    if(y==11) flybk<=0;
                    if(y==524) begin flybk<=1; frame_end<=1; end
                end
                x<=x==799 ? 0 : x+1;
                if(take_byte) begin
                    #1;
                    if(pixel_valid!==1 || pixel!==8'ha5)
                        $fatal(1,"Bad video byte %0d in mode %0d",pixels_read,video_mode);
                    pixels_read=pixels_read+1;
                end
            end
        end
        reg sd_clk=0; always #4 sd_clk=~sd_clk;
        reg sd_rst=1;
        wire [15:0] dq;
        wire [12:0] sa;
        wire [1:0] ba,dqm;
        wire cs,ras,cas,wen;
        sdram #(.ARM3_MODE(1)) ctrl(
            .sd_clk(sd_clk),.sd_rst(sd_rst),.sd_dq(dq),.sd_addr(sa),
            .sd_ba(ba),.sd_dqm(dqm),.sd_cs_n(cs),.sd_ras_n(ras),
            .sd_cas_n(cas),.sd_we_n(wen),.sd_ready(ram_ready),
            .wb_clk(clk),.wb_stb(mem_stb),.wb_cyc(mem_cyc),.wb_we(mem_we),
            .wb_adr(mem_addr),.wb_sel(mem_sel),.wb_cti(mem_cti),
            .wb_dat_i(cpu_wdata),.wb_dat_o(mem_rdata),.wb_ack(mem_ack)
        );
        arm3_sdram_model chip(.sd_clk(sd_clk),.dq(dq),.sa(sa),.ba(ba),
            .dqm(dqm),.cs(cs),.ras(ras),.cas(cas),.wen(wen));
        integer m;
        initial begin
            #1;
            for(m=0;m<256;m=m+1) begin
                {chip.mem[8192+2*m+1],chip.mem[8192+2*m]}=rom[m];
                {chip.mem[2*m+1],chip.mem[2*m]}=ram[m];
            end
            for(m=2048;m<4096;m=m+1) chip.mem[m]=16'ha5a5;
            repeat(5) @(negedge sd_clk);
            sd_rst=0;
        end
        assign result64={chip.mem[129],chip.mem[128]};
        assign result65={chip.mem[131],chip.mem[130]};
        assign result66={chip.mem[133],chip.mem[132]};
    end else begin: simplified_backend
        assign display_req=0;
        assign mem_rdata=mdata;
        assign mem_ack=simple_ack;
        assign ram_ready=1;
        assign result64=ram[64];
        assign result65=ram[65];
        assign result66=ram[66];
    end endgenerate
    reg active=0, finished=0;
    reg [23:2] burst_addr;
    reg [1:0] word_no;
    reg burst_we;
    integer i, b, bus_reads=0, bus_writes=0;
    integer hit_count=0, fill_count=0;
    always @(posedge clk) begin
        if(!reset && video_burst!==(vidak && video_words%4==0))
            $fatal(1,"Bad video burst pulse");
        if(video_burst) dma_grants<=dma_grants+1;
        if(vidak) begin
            video_words <= video_words+1;
            if(video_words==3) vidrq <= 0;
        end
        if(sndak) begin
            if(mem_rdata !== (32'h76543210 + sound_words))
                $fatal(1,"sound DMA word %0d corrupt: %h",sound_words,mem_rdata);
            sound_words <= sound_words+1;
            if(sound_words==3 || sound_words==7) sndrq <= 0;
        end
        if(!reset && cpu.arm3_path.u_fetch.retire_fast &&
           cpu.arm3_path.u_fetch.hit_ready) hit_count <= hit_count+1;
        if(!reset && cpu.arm3_path.u_fetch.fill_write) fill_count <= fill_count+1;
        if (REAL_SDRAM) begin
            if (mem_ack && mem_we) bus_writes<=bus_writes+1;
            if (mem_ack && !mem_we) bus_reads<=bus_reads+1;
        end else begin
        simple_ack<=0;
        if(reset || !mem_cyc || !mem_stb) begin
            active<=0; finished<=0;
        end else if(!active) begin
            active<=1; word_no<=0; burst_addr<=mem_addr; burst_we<=mem_we;
        end else if(!finished) begin
            simple_ack<=1;
            if(burst_we) begin
                if(burst_addr[23:21] == 3'b010) $fatal(1,"unexpected ROM write");
                for(b=0;b<4;b=b+1)
                    if(mem_sel[b]) ram[burst_addr[9:2]][b*8+:8] <= cpu_wdata[b*8+:8];
                bus_writes<=bus_writes+1;
                finished<=1;
            end else begin
                mdata <= burst_addr[23:21] == 3'b010 ?
                         rom[burst_addr[9:2]] : ram[burst_addr[9:2]];
                burst_addr[3:2]<=burst_addr[3:2]+1'b1;
                bus_reads<=bus_reads+1;
                word_no<=word_no+1'b1;
                if(word_no==3) finished<=1;
            end
        end
        end
    end

    `include "sim/arm3/arm3_timing.svh"
    initial begin
        full_frame=$test$plusargs("FULL_FRAME");
        if (!$value$plusargs("VIDEO_MODE=%d",video_mode)) video_mode=0;
        for(i=0;i<256;i=i+1) begin rom[i]=32'he1a00000; ram[i]=0; end
        if ($value$plusargs("TIMING_ADDS=%d",timing_adds)) begin
            if (!$value$plusargs("TIMING_CONTROL=%d",timing_control))
                $fatal(1,"Missing TIMING_CONTROL");
            run_timing(timing_adds,timing_control);
        end
        rom[0]=32'he59ff000;
        rom[2]=32'h03800020;
        rom[8]=32'hee100f10;
        rom[9]=32'he3e01000;
        rom[10]=32'hee031f10;
        rom[11]=32'hee041f10;
        rom[12]=32'he3a01003;
        rom[13]=32'hee021f10;
        rom[14]=32'hee122f10;
        rom[15]=32'heb00001f;
        rom[16]=32'he3a04042;
        rom[17]=32'he5834000;
        rom[18]=32'he5935000;
        rom[19]=32'he2844001;
        rom[20]=32'he5834000;
        rom[21]=32'he5936000;
        rom[22]=32'he2844001;
        rom[23]=32'he1037094;
        rom[24]=32'he5938000;
        rom[25]=32'hee010f10;
        rom[26]=32'he593a000;
        rom[27]=32'he5830004;
        rom[28]=32'heb000038;
        rom[29]=32'he3a03401;
        rom[30]=32'he5934000;
        rom[31]=32'heafffffe;
        ram[4]=32'he59ff000;
        ram[6]=32'h03800080;
        rom[32]=32'he3a0c07d;
        rom[33]=32'he3a03c01;
        rom[34]=32'he583c008;
        rom[35]=32'heafffffe;
        rom[48]=32'he59fb01c;
        rom[49]=32'he58b0000;
        rom[50]=32'he59fb018;
        rom[51]=32'he58b0000;
        rom[52]=32'he59fb014;
        rom[53]=32'he58b0000;
        rom[54]=32'he59fb010;
        rom[55]=32'he58b0000;
        rom[56]=32'hea000003;
        rom[57]=32'h03680080;
        rom[58]=32'h036a0084;
        rom[59]=32'h036c0000;
        rom[60]=32'h036e0800;
        rom[61]=32'hea000009;
        rom[72]=32'he3a03d06;
        rom[73]=32'he3a01011;
        rom[74]=32'he3a04044;
        rom[75]=32'he3a09099;
        rom[76]=32'he8230212;
        rom[77]=32'he283300c;
        rom[78]=32'he3a01000;
        rom[79]=32'he3a04000;
        rom[80]=32'he3a09000;
        rom[81]=32'he8330212;
        rom[82]=32'he1a0b003;
        rom[83]=32'he3a03c01;
        rom[84]=32'he1a0f00e;
        rom[86]=32'hee020f10;
        rom[87]=32'heaffffef;
        for(i=0;i<8;i=i+1) ram[128+i]=32'h76543210+i;
        repeat(5) @(negedge clk);
        wait(ram_ready===1'b1);
        @(negedge clk); reset=0;
        wait(cpu.cache_enable===1'b1);
        @(negedge clk); flybk=0; vidrq=1;
        wait(memc_dut.memc_control[11]===1'b1);
        @(negedge clk); sndrq=1;
        wait(sound_words==4);
        repeat(3) @(negedge clk); sndrq=1;
        wait(sound_words==8);
        wait(result65===32'h41560300);
        wait(result66===32'h0000007d);
        repeat(10) @(posedge clk);
        if(overlay) $fatal(1,"ROM overlay did not turn off");
        if(cpu.u_execute.u_register_bank.r2 !== 3 ||
           cpu.u_execute.u_register_bank.r5 !== 32'h42 ||
           cpu.u_execute.u_register_bank.r6 !== 32'h43 ||
           cpu.u_execute.u_register_bank.r7 !== 32'h43 ||
           cpu.u_execute.u_register_bank.r8 !== 32'h44 ||
           cpu.u_execute.u_register_bank.r10 !== 32'h44 ||
           result64 !== 32'h44)
            $fatal(1,"wrong ARM program results: r2=%h r5=%h r6=%h r7=%h r8=%h r10=%h ram=%h",
                   cpu.u_execute.u_register_bank.r2,cpu.u_execute.u_register_bank.r5,
                   cpu.u_execute.u_register_bank.r6,cpu.u_execute.u_register_bank.r7,
                   cpu.u_execute.u_register_bank.r8,cpu.u_execute.u_register_bank.r10,result64);
        if(mtrans_da_checks!=4 || mtrans_da_cached!=2 || mtrans_da_uncached!=2 ||
           cpu.u_execute.u_register_bank.r11!==32'h174 || cpu.u_execute.u_register_bank.r1!==32'h11 ||
           cpu.u_execute.u_register_bank.r4!==32'h44 ||
           cpu.u_execute.u_register_bank.r9!==32'h99)
            $fatal(1,"MTRANS DA regression: checks=%d cached=%d uncached=%d r11=%h r1=%h r4=%h r9=%h",mtrans_da_checks,mtrans_da_cached,mtrans_da_uncached,cpu.u_execute.u_register_bank.r11,
                   cpu.u_execute.u_register_bank.r1,cpu.u_execute.u_register_bank.r4,
                   cpu.u_execute.u_register_bank.r9);
        if(hit_count==0 || fill_count==0) $fatal(1,"CPU didn't exercise both cache hits and fills");
        if(video_words!=4) $fatal(1,"DMA burst did not complete exactly four words: %0d",video_words);
        $display("PASS Amber + ARM3 + MEMC (real SDRAM=%0d): hits=%0d fill words=%0d SDRAM read words=%0d writes=%0d video DMA words=%0d sound DMA words=%0d",
                 REAL_SDRAM, hit_count, fill_count,bus_reads,bus_writes,video_words,sound_words);
        $display("PASS CPU MTRANS DA: %0d executed block transfers, cache on and off",mtrans_da_checks);
        $finish;
    end
    initial begin
        #25000000;
        $display("PC=%h addr=%h cpu state=%h fetch state=%h overlay=%b r0=%h",
                 cpu.u_execute.u_register_bank.r15,adr,cpu.u_decode.control_state,
                 cpu.arm3_path.u_fetch.state,overlay,cpu.u_execute.u_register_bank.r0);
        $fatal(1,"CPU integration timeout");
    end
endmodule
