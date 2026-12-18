`timescale 1ns/1ps
// Real VIDC DMA FIFO -> mixer: distinct byte/voice, every stereo position,
// signed samples, sample cadence and pause/restart of a DMA burst.
module tb_vidc_sound;
    reg clk=0; always #5 clk=~clk;
    reg rst=1, wr=0, ce=0;
    reg [31:0] cpu_data=0, dma_data=0;
    wire rq, en, valid;
    wire [7:0] sample;
    wire [15:0] left,right;
    reg ak=0, allow_dma=1;
    integer words=0, divider=0, limit=-1;
    reg [63:0] frame=0;
    integer j,p,k,checks=0,frames=0;
    integer old_slot, old_cycles, cycles=0;
    reg [15:0] expected_l,expected_r;
    vidc_dmachannel fifo(.clkcpu(clk),.clkdev(clk),.cedev(ce),
        .rst_cpu(rst),.rst_dev(rst),.ak(ak),.rq(rq),.cpu_data(dma_data),
        .stall(1'b0),.dev_ak(en),.dev_data(sample),.dev_valid(valid));
    vidc_audio_aligned mix(.cpu_clk(clk),.cpu_wr(wr),.cpu_data(cpu_data),
        .aud_clk(clk),.aud_ce(ce),.aud_rst(rst),.aud_data(sample),.aud_valid(valid),
        .aud_en(en),.aud_left(left),.aud_right(right));

    always @(negedge clk) begin
        if(rst) begin divider=0; ce=0; ak=0; words=0; end
        else begin
            divider=(divider+1)%8; ce=(divider==0);
            ak=rq && allow_dma && (limit<0 || words<limit);
            dma_data=words%2==0?frame[31:0]:frame[63:32];
            if(ak) words=words+1;
        end
    end
    // Independent slot/data scoreboard. At each valid byte the mixer's
    // current voice must match its position in the DMA byte stream.
    integer byte_no=0, last_read_tick=-1;
    always @(posedge clk) begin
        cycles<=cycles+1;
        if(rst) begin byte_no<=0; last_read_tick<=-1; frames<=0; end
        else begin
            if(en) begin
                if(last_read_tick>=0 && cycles-last_read_tick!=32)
                    $fatal(1,"sample period changed: %d cycles",cycles-last_read_tick);
                last_read_tick<=cycles;
            end
            if(mix.sample_pending && valid) begin
                if(mix.channel !== byte_no[2:0] || sample !== frame[8*byte_no[2:0]+:8])
                    $fatal(1,"FIFO/mixer slot mismatch: slot=%d byte=%d sample=%h expected=%h",mix.channel,byte_no,sample,frame[8*byte_no[2:0]+:8]);
                byte_no<=byte_no+1;
                if(byte_no[2:0]==7) frames<=frames+1;
            end
        end
    end
    task write_reg(input [31:0] d);
        @(negedge clk); cpu_data=d; wr=1;
        @(negedge clk); wr=0;
    endtask
    task setup(input integer voice,input integer pan,input [7:0] value,input integer dma_limit);
        begin
            @(negedge clk); rst=1; frame=0; frame[8*voice+:8]=value;
            limit=dma_limit; allow_dma=1;
            repeat(6) @(negedge clk);
            for(k=0;k<8;k=k+1) write_reg(32'h60000000 | (((k+1)%8)<<26) | (k==voice?pan:0));
            // Four audio enables per sample slot; enables are eight clocks apart.
            write_reg(32'hc0000103);
            @(negedge clk); rst=0;
        end
    endtask
    task compare_frame(input [15:0] l,input [15:0] r);
        begin
            wait(frames>=3); @(negedge clk);
            if(left!==l || right!==r) $fatal(1,"mix mismatch got L%h R%h expected L%h R%h",left,right,l,r);
            checks++;
        end
    endtask
    initial begin
        // Every voice, including channel 7 (stereo register address 0x60).
        for(j=0;j<8;j=j+1) begin
            setup(j,1,8'he0,-1); compare_frame(16'h07f0,0);
            setup(j,7,8'he1,-1); compare_frame(0,-16'sd2032);
        end
        // All seven documented stereo-image positions, positive and negative.
        for(p=1;p<=7;p=p+1) begin
            case(p)
                1: begin expected_l=2032; expected_r=0; end
                2: begin expected_l=1524; expected_r=508; end
                3: begin expected_l=1270; expected_r=762; end
                4: begin expected_l=1016; expected_r=1016; end
                5: begin expected_l=762; expected_r=1270; end
                6: begin expected_l=508; expected_r=1524; end
                7: begin expected_l=0; expected_r=2032; end
            endcase
            setup(3,p,8'he0,-1); compare_frame(expected_l,expected_r);
            setup(3,p,8'he1,-1); compare_frame(-expected_l,-expected_r);
        end
        // Pause after the first 32-bit word (half an 8-voice frame).
        // Channel 4 must not rotate during empty reads, and resume correctly.
        setup(0,1,8'he0,1);
        wait(byte_no==4); repeat(200) @(negedge clk);
        if(byte_no!=4 || mix.channel!=4 || left!==0 || right!==0)
            $fatal(1,"FIFO underrun lost stereo phase or emitted stale audio");
        limit=-1; compare_frame(16'h07f0,0);
        $display("PASS VIDC sound: %0d frame checks, all 8 voices, all 7 pan positions, signed samples, exact cadence, underrun recovery",checks);
        $finish;
    end
    initial begin #20000000; $fatal(1,"global timeout"); end
endmodule
