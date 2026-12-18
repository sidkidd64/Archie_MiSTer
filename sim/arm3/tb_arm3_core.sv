`timescale 1ns/1ps
// Real Amber + ARM3 fetch + Archie MEMC. Run against either a simplified
// burst slave or the real SDRAM controller and small pin-level SDRAM model.
// No ROM image or proprietary OS content is needed.
module tb_arm3_core #(parameter REAL_SDRAM=0);
    reg clk=0; always #(REAL_SDRAM ? 12 : 5) clk=~clk;
    reg reset=1;
    reg flybk=1, vidrq=0, sndrq=0;
    wire vidak, sndak;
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
        .i_rom_overlay(overlay),.i_system_rdy(!reset),
        .o_wb_adr(adr),.o_wb_sel(sel),.o_wb_we(we),.i_wb_dat(cpu_rdata),
        .o_wb_dat(cpu_wdata),.o_wb_cyc(cyc),.o_wb_stb(stb),
        .i_wb_ack(ack),.i_wb_err(err),.o_wb_tga(spvmd)
    );
    memc #(.ARM3_MODE(1)) memc_dut (
        .clkcpu(clk),.rst_i(reset),.rom_overlay_o(overlay),
        .cpu_we(we),.cpu_stb(stb),.cpu_cyc(cyc),.cpu_err(err),.cpu_ack(ack),
        .cpu_dout(cpu_rdata),.cpu_address(adr[25:0]),.cpu_sel(sel),.spvmd(spvmd),
        .mem_addr_o(mem_addr),.mem_stb_o(mem_stb),.mem_cyc_o(mem_cyc),
        .mem_we_o(mem_we),.mem_sel_o(mem_sel),.mem_dat_i(mem_rdata),.mem_ack_i(mem_ack),
        .mem_cti_o(mem_cti),.flybk(flybk),.sndrq(sndrq),.sndak(sndak),.vidrq(vidrq),.vidak(vidak),.currq(1'b0)
    );
    reg [31:0] rom[0:255], ram[0:255];
    reg [31:0] mdata=0;
    wire ram_ready;
    wire [31:0] result64, result65, result66;
    generate if(REAL_SDRAM) begin: physical_backend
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
            // ROM and RAM test vectors are prepared at time zero. Bank 1
            // models the MEMC high ROM window, bank 0 models logical RAM.
            #1;
            for(m=0;m<256;m=m+1) begin
                {chip.mem[8192+2*m+1],chip.mem[8192+2*m]}=rom[m];
                {chip.mem[2*m+1],chip.mem[2*m]}=ram[m];
            end
            repeat(5) @(negedge sd_clk);
            sd_rst=0;
        end
        assign result64={chip.mem[129],chip.mem[128]};
        assign result65={chip.mem[131],chip.mem[130]};
        assign result66={chip.mem[133],chip.mem[132]};
    end else begin: simplified_backend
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
        if(vidak) begin
            video_words <= video_words+1;
            if(video_words==3) vidrq <= 0;
        end
        // Both DMA jobs compete with the CPU's cache activity. Sound must
        // see all eight words in the two bursts, in the correct order.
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

    // Original test program assembled directly from ARMv2a opcodes:
    // reset overlay -> ROM, configure CP15, load/store/byte write,
    // cache flush, SWP and final marker.
    initial begin
        for(i=0;i<256;i=i+1) begin rom[i]=32'he1a00000; ram[i]=0; end
        rom[0]=32'he59ff000; // ldr pc,[pc,#0]
        rom[2]=32'h03800020;
        rom[8]=32'hee100f10; // mrc p15,0,r0,c0,c0,0
        rom[9]=32'he3e01000; // mvn r1,#0
        rom[10]=32'hee031f10; // mcr p15,0,r1,c3,c0,0
        rom[11]=32'hee041f10; // mcr p15,0,r1,c4,c0,0
        rom[12]=32'he3a01003; // mov r1,#3
        rom[13]=32'hee021f10; // mcr p15,0,r1,c2,c0,0
        rom[14]=32'hee122f10; // mrc p15,0,r2,c2,c0,0
        rom[15]=32'heb00001f; // bl sound_setup (ROM word 48)
        rom[16]=32'he3a04042; // mov r4,#0x42
        rom[17]=32'he5834000; // str r4,[r3]
        rom[18]=32'he5935000; // ldr r5,[r3]
        rom[19]=32'he2844001; // add r4,r4,#1
        rom[20]=32'he5834000; // str r4,[r3]
        rom[21]=32'he5936000; // ldr r6,[r3]
        rom[22]=32'he2844001; // add r4,r4,#1
        rom[23]=32'he1037094; // swp r7,r4,[r3]
        rom[24]=32'he5938000; // ldr r8,[r3]
        rom[25]=32'hee010f10; // mcr p15,0,r0,c1,c0,0
        rom[26]=32'he593a000; // ldr r10,[r3]
        rom[27]=32'he5830004; // str r0,[r3,#4] : pass marker
        rom[28]=32'he3a03401; // mov r3,#0x01000000 (unmapped)
        rom[29]=32'he5934000; // ldr r4,[r3] -> data abort
        rom[30]=32'heafffffe; // b . (must not reach)
        // Data abort vector 0x10 in logical RAM: jump to high ROM handler.
        ram[4]=32'he59ff000;
        ram[6]=32'h03800080;
        rom[32]=32'he3a0c07d; // mov r12,#0x7d
        rom[33]=32'he3a03c01; // mov r3,#0x100
        rom[34]=32'he583c008; // str r12,[r3,#8] : data abort marker
        rom[35]=32'heafffffe; // b .
        // Configure a physical sound buffer through actual MEMC registers,
        // not testbench forces. The sound write must not disturb L1 tags.
        rom[48]=32'he59fb01c; // ldr r11,[pc,#28] -> word 57 Sstart
        rom[49]=32'he58b0000; // str r0,[r11]
        rom[50]=32'he59fb018; // -> word 58 SendN
        rom[51]=32'he58b0000;
        rom[52]=32'he59fb014; // -> word 59 Sptr
        rom[53]=32'he58b0000;
        rom[54]=32'he59fb010; // -> word 60 control, sound DMA enabled
        rom[55]=32'he58b0000;
        rom[56]=32'hea000003; // branch to word 61 (skip literals)
        rom[57]=32'h03680080; // Sstart=0x200
        rom[58]=32'h036a0084; // SendN=0x210 (two 16-byte bursts)
        rom[59]=32'h036c0000;
        rom[60]=32'h036e0800;
        rom[61]=32'he3a03c01; // displaced mov r3,#0x100
        rom[62]=32'he1a0f00e; // mov pc,lr (return to word 16)
        for(i=0;i<8;i=i+1) ram[128+i]=32'h76543210+i;
        repeat(5) @(negedge clk);
        wait(ram_ready===1'b1);
        @(negedge clk); reset=0;
        // A video fetch requests the SDRAM during an actual CPU/cache run.
        wait(cpu.cache_enable===1'b1);
        @(negedge clk); flybk=0; vidrq=1;
        // Trigger sound while CPU is in the main program.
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
        if(hit_count==0 || fill_count==0) $fatal(1,"CPU didn't exercise both cache hits and fills");
        if(video_words!=4) $fatal(1,"DMA burst did not complete exactly four words: %0d",video_words);
        $display("PASS Amber + ARM3 + MEMC (real SDRAM=%0d): hits=%0d fill words=%0d SDRAM read words=%0d writes=%0d video DMA words=%0d sound DMA words=%0d",
                 REAL_SDRAM, hit_count, fill_count,bus_reads,bus_writes,video_words,sound_words);
        $finish;
    end
    initial begin
        #2000000;
        $display("PC=%h addr=%h cpu state=%h fetch state=%h overlay=%b r0=%h",
                 cpu.u_execute.u_register_bank.r15,adr,cpu.u_decode.control_state,
                 cpu.arm3_path.u_fetch.state,overlay,cpu.u_execute.u_register_bank.r0);
        $fatal(1,"CPU integration timeout");
    end
endmodule
