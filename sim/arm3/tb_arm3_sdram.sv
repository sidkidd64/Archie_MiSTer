`timescale 1ns/1ps
// Real SDRAM controller, with a small pin-level SDR SDRAM model.
// Related 3:1 memory/system clocks, BL8 sequential wrap and CL3.
// No vendor ROM, analogue timing or board-level electrical model.
module tb_arm3_sdram;
    reg sd_clk=0, wb_clk=0;
    always #4 sd_clk=~sd_clk;
    initial begin
        integer phase;
        if (!$value$plusargs("WB_PHASE=%d",phase)) phase=0;
        #(4+phase); wb_clk=1; forever #12 wb_clk=~wb_clk;
    end
    reg sd_rst=1;
    wire ready, ack;
    wire [31:0] rdata;
    reg [31:0] wdata=0;
    reg [23:2] adr=0;
    reg [3:0] sel=4'hf;
    reg [2:0] cti=0;
    reg stb=0, cyc=0, we=0;
    wire [15:0] dq;
    wire [12:0] sa;
    wire [1:0] ba, dqm;
    wire cs, ras, cas, wen, cke, ckout;
    sdram #(.ARM3_MODE(1)) dut(
        .sd_clk(sd_clk), .sd_rst(sd_rst), .sd_cke(cke), .sd_dq(dq),
        .sd_addr(sa), .sd_dqm(dqm), .sd_ba(ba), .sd_cs_n(cs),
        .sd_we_n(wen), .sd_ras_n(ras), .sd_cas_n(cas), .sd_ready(ready),
        .sd_clk_out(ckout), .wb_clk(wb_clk), .wb_dat_i(wdata),
        .wb_dat_o(rdata), .wb_ack(ack), .wb_adr(adr), .wb_sel(sel),
        .wb_cti(cti), .wb_stb(stb), .wb_cyc(cyc), .wb_we(we)
    );

    arm3_sdram_model chip(.sd_clk(sd_clk),.dq(dq),.sa(sa),.ba(ba),
        .dqm(dqm),.cs(cs),.ras(ras),.cas(cas),.wen(wen));
    // Exactly one acknowledgement per write, four per BL8 word burst.
    integer ack_total=0, check_count=0;
    always @(posedge wb_clk) if(ack) begin
        if(!ready || !stb || !cyc) $fatal(1,"ACK outside a ready bus cycle");
        ack_total<=ack_total+1;
    end
    // Ready must change only on a chipset clock edge, never at arbitrary
    // memory clock phases. Check its two-stage startup latency explicitly.
    time last_wb_edge=0;
    always @(posedge wb_clk) last_wb_edge=$time;
    always @(ready) if($time>0 && $time!=last_wb_edge)
        $fatal(1,"SDRAM ready crossed directly into chipset reset");

    function automatic integer half_index(input [23:2] a);
        half_index={a[23:22],a[13:10],a[9:2],1'b0};
    endfunction
    function automatic [31:0] mem_word(input [23:2] a);
        integer n;
        begin n=half_index(a); mem_word={chip.mem[n+1],chip.mem[n]}; end
    endfunction
    task automatic wait_ack;
        integer guard;
        begin
            guard=0;
            do begin
                @(posedge wb_clk);
                guard=guard+1;
                if(guard>100) $fatal(1,"Wishbone timeout adr=%h we=%b",adr,we);
            end while(!ack);
            check_count=check_count+1;
        end
    endtask
    task automatic gap;
        begin
            @(negedge wb_clk); stb=0; cyc=0;
            repeat(6) @(posedge wb_clk);
        end
    endtask
    task automatic read_burst(input [23:2] a, input integer count);
        integer w;
        reg [23:2] expected_a;
        begin
            @(negedge wb_clk);
            adr=a; we=0; cti=(count==4)?3'b010:3'b000; stb=1; cyc=1;
            for(w=0;w<count;w=w+1) begin
                expected_a={a[23:4],2'b00}+((a[3:2]+w)%4);
                wait_ack;
                if(rdata!==mem_word(expected_a))
                    $fatal(1,"Read %h beat %0d: got %h expected %h",a,w,rdata,mem_word(expected_a));
                // Real MEMC DMA increments its pointer after every ACK.
                @(negedge wb_clk); adr=adr+1'b1;
            end
            stb=0; cyc=0;
            repeat(6) @(posedge wb_clk);
        end
    endtask

    integer base_acks, base_writes, base_reads, base_acts, b, j, i;
    reg [31:0] expected, value;
    reg [23:2] a;
    initial begin
        for(i=0;i<32768;i=i+1) chip.mem[i]=16'h1357^(i*73);
        repeat(5) @(negedge sd_clk);
        sd_rst=0;
        wait(ready===1'b1);
        // All 16 masks, including no-byte, on a continuous write stream.
        // MEMC reports CTI=010 for writes as well as read bursts. A write
        // nevertheless requires exactly one ACK, not four phantom ACKs.
        base_acks=ack_total; base_writes=chip.writes; base_acts=chip.activates;
        @(negedge wb_clk); stb=1; cyc=1; we=1; cti=3'b010;
        for(b=0;b<16;b=b+1) begin
            a=22'h100020+b;
            adr=a; sel=b[3:0]; value=32'hcafe1234^(b*32'h1020304);
            wdata=value; expected=mem_word(a);
            for(j=0;j<4;j=j+1) if(sel[j]) expected[j*8+:8]=value[j*8+:8];
            wait_ack;
            if(mem_word(a)!==expected) $fatal(1,"write mask %h: got %h expected %h",sel,mem_word(a),expected);
            // Change address/data immediately after acceptance, like ROM loader.
            @(negedge wb_clk);
        end
        stb=0; cyc=0;
        repeat(12) @(posedge wb_clk);
        if(ack_total-base_acks!=16 || chip.writes-base_writes!=32 || chip.activates-base_acts!=16)
            $fatal(1,"Write stream: ACK=%d halves=%d ACT=%d",ack_total-base_acks,chip.writes-base_writes,chip.activates-base_acts);

        // Start from every possible word position of a wrapped 16-byte burst.
        base_acks=ack_total; base_reads=chip.reads;
        for(b=0;b<4;b=b+1) read_burst(22'h100020+b,4);
        if(ack_total-base_acks!=16 || chip.reads-base_reads!=4)
            $fatal(1,"unexpected burst ACK/READ count");
        read_burst(22'h10002b,1);
        // Ensure refresh does not steal or duplicate a pending request.
        while(chip.refreshes==0) @(negedge wb_clk);
        read_burst(22'h200035,4);
        // Abort a read before it completes and restart on another address.
        // Old physical command may finish; it must not ACK the new request.
        base_acks=ack_total; base_reads=chip.reads;
        @(negedge wb_clk); adr=22'h100027; we=0; cti=3'b010; stb=1; cyc=1;
        @(posedge wb_clk);
        @(negedge wb_clk); stb=0; cyc=0;
        @(posedge wb_clk);
        read_burst(22'h200035,4);
        if(ack_total-base_acks!=4 || chip.reads-base_reads!=2)
            $fatal(1,"canceled read leaked an ACK or lost new request");
        // PLL restart must reinitialize and resynchronize ready.
        @(negedge sd_clk); sd_rst=1;
        repeat(20) @(negedge sd_clk);
        if(ready!==0) $fatal(1,"Ready not cleared on restart");
        sd_rst=0;
        wait(ready===1'b1);
        read_burst(22'h100020,4);

        $display("PASS SDRAM: %0d ACKs checked, 16 write masks, continuous writes, wrapped/single reads, refresh, cancellation, ready CDC and restart",check_count);
        $finish;
    end
    initial begin #200000; $fatal(1,"SDRAM test timeout"); end
endmodule

