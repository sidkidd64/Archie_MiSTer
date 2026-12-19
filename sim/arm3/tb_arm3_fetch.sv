`timescale 1ns/1ps
module tb_arm3_fetch;
    reg clk=0;
    always #5 clk=~clk;
    reg reset=1, ready=1, overlay=0, cache_en=1, shared=1, monitor=0;
    reg flush=0, config_flush=0;
    reg [31:0] cacheable=32'hffffffff, updateable=32'h0000ffff, disruptive=0;
    reg [31:0] addr=0, addr_next=0, wdata=0;
    reg valid=0, we=0, exclusive=0, privileged=1;
    reg [3:0] sel=4'hf;
    wire [31:0] read_data, wb_addr, wb_wdata;
    wire stall, abort, wb_cyc, wb_stb, wb_we, wb_tga;
    wire [3:0] wb_sel;
    reg [31:0] wb_rdata=0;
    reg ack=0, err=0;
    arm3_fetch dut (
        .i_clk(clk),.i_reset(reset),.i_address(addr),.i_address_nxt(addr_next),
        .i_address_valid(valid),.i_write_data(wdata),.i_write_enable(we),
        .i_byte_enable(sel),.i_exclusive(exclusive),.i_translate(privileged),
        .i_system_rdy(ready),.i_rom_overlay(overlay),
        .i_cache_enable(cache_en),.i_cache_shared(shared),.i_cache_monitor(monitor),
        .i_cache_flush(flush),.i_cache_config_flush(config_flush),
        .i_cacheable_area(cacheable),.i_updateable_area(updateable),
        .i_disruptive_area(disruptive),
        .o_read_data(read_data),.o_fetch_stall(stall),.o_fetch_abort(abort),
        .o_wb_adr(wb_addr),.o_wb_dat(wb_wdata),.o_wb_sel(wb_sel),
        .o_wb_we(wb_we),.o_wb_cyc(wb_cyc),.o_wb_stb(wb_stb),.o_wb_tga(wb_tga),
        .i_wb_dat(wb_rdata),.i_wb_ack(ack),.i_wb_err(err)
    );
    // Wishbone slave: variable-latency, one acknowledgement per STB.
    // Addresses alias to this small RAM deliberately; the test explicitly
    // exercises the cache's virtual tagging and alias invalidation.
    reg [31:0] mem[0:4095];
    integer reads=0, writes=0, k;
    integer delay_count=0;
    reg active=0, completed=0;
    reg [31:0] saved_addr, saved_dat;
    reg [3:0] saved_sel;
    reg saved_we, saved_tga;
    reg error_enable=0;
    reg [31:0] error_address=0;
    always @(posedge clk) begin
        ack <= 0; err <= 0;
        if(reset || !wb_stb) begin
            active <= 0; completed <= 0; delay_count <= 0;
        end else if(!active) begin
            active <= 1;
            saved_addr <= wb_addr; saved_dat <= wb_wdata; saved_sel <= wb_sel;
            saved_we <= wb_we; saved_tga <= wb_tga;
            delay_count <= reads%3;
        end else if (!completed) begin
            if (saved_addr !== wb_addr || saved_dat !== wb_wdata ||
                saved_sel !== wb_sel || saved_we !== wb_we || saved_tga !== wb_tga)
                $fatal(1,"Wishbone signals changed before completion");
            if (delay_count != 0) delay_count <= delay_count-1;
            else begin
                completed <= 1;
                if (error_enable && wb_addr == error_address) err <= 1;
                else begin
                    ack <= 1;
                    if (wb_we) begin
                        for(k=0;k<4;k=k+1)
                            if(wb_sel[k]) mem[wb_addr[13:2]][8*k+:8] <= wb_wdata[8*k+:8];
                        writes <= writes+1;
                    end else begin
                        wb_rdata <= mem[wb_addr[13:2]];
                        reads <= reads+1;
                    end
                end
            end
        end
    end

    integer checks=0;
    task check(input bit ok, input string msg);
        if (!ok) $fatal(1,"%s",msg);
        else checks=checks+1;
    endtask
    task access(input [31:0] a, input bit wr, input [31:0] d,
                input [3:0] lanes, input bit lock, input bit expected_error,
                output [31:0] result);
        integer cycles;
        bit retired;
        begin
            @(negedge clk);
            addr=a; addr_next=a; valid=1; we=wr; wdata=d; sel=lanes; exclusive=lock;
            cycles=0; retired=0;
            while(!retired && cycles<300) begin
                @(posedge clk); cycles++;
                if(!stall) begin
                    result=read_data;
                    check(abort===expected_error,"wrong abort status");
                    retired=1;
                end
            end
            check(retired,"CPU access timed out");
            @(negedge clk); valid=0; we=0; exclusive=0;
        end
    endtask
    task rd(input [31:0] a, input [31:0] expected, input integer bus_reads);
        integer before_r;
        reg [31:0] d;
        begin
            before_r=reads;
            access(a,0,0,4'hf,0,0,d);
            check(d===expected,$sformatf("read %h got %h expected %h",a,d,expected));
            check(reads-before_r==bus_reads,$sformatf("read %h external words %0d expected %0d",a,reads-before_r,bus_reads));
        end
    endtask
    task wr(input [31:0] a, input [31:0] d, input [3:0] lanes);
        integer before_w;
        reg [31:0] unused;
        begin
            before_w=writes;
            access(a,1,d,lanes,0,0,unused);
            check(writes-before_w==1,"write-through must issue exactly one external write");
        end
    endtask
    task flush_cache;
        @(negedge clk); flush=1;
        @(negedge clk); flush=0;
    endtask
    function automatic [31:0] stream_address(input integer n);
        // Every step changes bank; tags and word offsets also change.
        stream_address=32'h1000+((n*17)%64)*64+(n%4)*16+((n/4)%4)*4;
    endfunction
    integer i, old_reads, old_writes, fc, mc, retire_count;
    integer bank, word_no, stream_no, mask, victim;
    reg [31:0] test_addr;
    reg [31:0] d;
    initial begin
        for(i=0;i<4096;i=i+1) mem[i]=32'hcafe0000+i;
        repeat(4) @(negedge clk);
        reset=0;
        // Exact average clock enables and cache-off/MCLK pacing.
        fc=0; mc=0;
        repeat(42) begin @(posedge clk); if(dut.f_tick) fc++; if(dut.m_tick) mc++; end
        check(fc==25 && mc==8,"clock ratio");
        @(negedge clk);
        // Wrapped four-word fill begins at the requested word.
        rd(32'h108,mem['h42],4);
        rd(32'h100,mem['h40],0);
        rd(32'h104,mem['h41],0);
        rd(32'h10c,mem['h43],0);
        wr(32'h104,32'h12345678,4'hf);
        rd(32'h104,32'h12345678,0);
        wr(32'h105,32'h0000aa00,4'b0010);
        rd(32'h104,32'h1234aa78,0);
        // A warmed sequential stream can retire on every FCLK enable.
        // Lookahead emulates the Amber pipeline advancing at a clock edge.
        @(negedge clk); addr=32'h100; addr_next=32'h104; valid=1;
        old_reads=reads;
        repeat(5) begin
            @(posedge clk);
            if(!stall) begin
                @(negedge clk); addr=addr_next; addr_next={addr[31:4],(addr[3:2]+2'd1),2'b00};
            end else @(negedge clk);
        end
        retire_count=0; fc=0;
        repeat(42) begin
            @(posedge clk);
            if(dut.f_tick) fc++;
            if(!stall) begin
                retire_count++;
                check(read_data===mem[addr[13:2]],"lookahead data mismatch");
                @(negedge clk); addr=addr_next; addr_next={addr[31:4],(addr[3:2]+2'd1),2'b00};
            end else @(negedge clk);
        end
        valid=0;
        check(retire_count==25 && fc==25 && reads==old_reads,"25 FCLK cache-hit cycles");
        // Measure consecutive external cycles (e.g. a mixer copying data to
        // a DMA buffer) with the ARM3 cache disabled. Use the variable-latency bus slave
        // to represent a mixture of short and longer transactions.
        cache_en=0;
        @(negedge clk); addr=32'h800; addr_next=addr+4; valid=1;
        retire_count=0;
        repeat(420) begin
            @(posedge clk);
            if(!stall) begin
                retire_count++;
                check(read_data===mem[addr[13:2]],"uncached streaming data mismatch");
                @(negedge clk); addr=addr_next; addr_next=addr+4;
            end else @(negedge clk);
        end
        // Finish the outstanding access before dropping valid.
        while(stall) @(negedge clk);
        @(posedge clk); @(negedge clk); valid=0;
        cache_en=1;
        $display("UNCACHED_STREAM: %0d words per 420 system cycles",retire_count);
        check(retire_count>=48,"uncached stream should exceed the old double-M-tick bottleneck");
        check(retire_count<=80,"uncached stream exceeds the 8 MHz retire ceiling");
        // Write misses never allocate.
        wr(32'h200,32'h98765432,4'hf);
        rd(32'h200,32'h98765432,4);
        // Cache disable still allows update-through.
        cache_en=0;
        rd(32'h104,32'h1234aa78,1);
        wr(32'h104,32'h87654321,4'hf);
        cache_en=1;
        rd(32'h104,32'h87654321,0);
        // Non-cacheable regions, physical RAM, IOC, overlay.
        cacheable[0]=0;
        rd(32'h300,mem['hc0],1); rd(32'h300,mem['hc0],1);
        cacheable[0]=1;
        rd(32'h02000300,mem['hc0],1);
        rd(32'h03000300,mem['hc0],1);
        overlay=1;
        rd(32'h00000300,mem['hc0],1);
        overlay=0;
        rd(32'h00000300,mem['hc0],4);
        // SWP read bypasses cache; lock held until its write.
        old_reads=reads;
        access(32'h104,0,0,4'hf,1,0,d);
        check(reads-old_reads==1 && wb_cyc && !wb_stb,"SWP read/lock");
        old_writes=writes;
        access(32'h104,1,32'h13572468,4'hf,0,0,d);
        check(writes-old_writes==1 && !wb_cyc,"SWP write/unlock");
        rd(32'h104,32'h13572468,0);
        // Separate/shared address spaces and CP15 flush.
        shared=0; config_flush=1;
        @(negedge clk); config_flush=0;
        rd(32'h104,32'h13572468,4);
        privileged=0;
        rd(32'h104,32'h13572468,4);
        privileged=1;
        rd(32'h104,32'h13572468,0);
        shared=1; config_flush=1;
        @(negedge clk); config_flush=0;
        rd(32'h104,32'h13572468,4);
        privileged=0;
        rd(32'h104,32'h13572468,0);
        // Update mask prevents cache writes.
        updateable[0]=0;
        wr(32'h104,32'h22222222,4'hf);
        rd(32'h104,32'h13572468,0);
        flush_cache();
        rd(32'h104,32'h22222222,4);
        updateable[0]=1;
        // Disruptive region flushes all cache tags, also with cache off.
        disruptive[24]=1;
        cache_en=0;
        wr(32'h03000000,32'h12345678,4'hf);
        cache_en=1;
        rd(32'h104,32'h22222222,4);
        // Physical alias writes and MEMC remap automatically invalidate.
        wr(32'h02000104,32'h33333333,4'hf);
        rd(32'h104,32'h33333333,4);
        wr(32'h03800000,32'h0,4'hf);
        rd(32'h104,32'h33333333,4);
        // Sound/video DMA pointer writes are NOT page-map changes.
        wr(32'h03680000,32'h0,4'hf); // Sstart
        wr(32'h036a0000,32'h0,4'hf); // SendN
        wr(32'h036c0000,32'h0,4'hf); // Sptr
        rd(32'h104,32'h33333333,0);
        wr(32'h036e0000,32'h0,4'hf); // MEMC control: conservative flush
        rd(32'h104,32'h33333333,4);
        // Aborted fill does not install a tag.
        error_enable=1; error_address=32'h40c;
        access(32'h400,0,0,4'hf,0,1,d);
        error_enable=0;
        rd(32'h400,mem['h100],4);
        // Aborted write does not update cache or RAM.
        error_enable=1; error_address=32'h400;
        access(32'h400,1,32'hdeaddead,4'hf,0,1,d);
        error_enable=0;
        rd(32'h400,mem['h100],0);
        // Fill all 256 lines (four banks, each 64 ways); neighboring
        // banks deliberately contain the same VA[25:6] tags with distinct
        // data. Read every word to catch a bank/way/word-select mismatch.
        flush_cache();
        for(bank=0;bank<4;bank=bank+1)
            for(i=0;i<64;i=i+1) begin
                test_addr=32'h1000+i*64+bank*16;
                rd(test_addr,mem[test_addr>>2],4);
            end
        for(i=0;i<64;i=i+1)
            for(bank=0;bank<4;bank=bank+1)
                for(word_no=0;word_no<4;word_no=word_no+1) begin
                    test_addr=32'h1000+i*64+bank*16+word_no*4;
                    rd(test_addr,mem[test_addr>>2],0);
                end
        // Exercise all write-through byte masks in all four data banks.
        // Each update must leave the corresponding way of the other
        // banks intact and must never allocate a new line.
        for(mask=0;mask<16;mask=mask+1) begin
            for(bank=0;bank<4;bank=bank+1) begin
                test_addr=32'h1000+mask*64+bank*16+(mask%4)*4;
                wr(test_addr,32'h12340000+mask*256+bank,mask[3:0]);
            end
            for(bank=0;bank<4;bank=bank+1) begin
                test_addr=32'h1000+mask*64+bank*16+(mask%4)*4;
                rd(test_addr,mem[test_addr>>2],0);
            end
        end
        // Full-speed lookahead across all four banks and high-tag changes.
        // Retire exactly 250 cache hits on the 250 F ticks of 420 clocks.
        @(negedge clk);
        stream_no=0; addr=stream_address(stream_no);
        addr_next=stream_address(stream_no+1); valid=1;
        old_reads=reads;
        repeat(5) begin
            @(posedge clk);
            if(!stall) begin
                check(read_data===mem[addr[13:2]],"bank warmup mismatch");
                stream_no++;
                @(negedge clk); addr=stream_address(stream_no); addr_next=stream_address(stream_no+1);
            end else @(negedge clk);
        end
        retire_count=0; fc=0;
        repeat(420) begin
            @(posedge clk);
            if(dut.f_tick) fc++;
            if(!stall) begin
                retire_count++;
                check(read_data===mem[addr[13:2]],"cross-bank lookahead mismatch");
                stream_no++;
                @(negedge clk); addr=stream_address(stream_no); addr_next=stream_address(stream_no+1);
            end else @(negedge clk);
        end
        valid=0;
        check(retire_count==250 && fc==250 && reads==old_reads,
              "banked cache must retain all 25/42 FCLK hit cycles");
        $display("BANKED_STREAM: %0d cache hits per 420 clocks across all four banks",retire_count);

        // A replacement in bank 0 must not disturb another bank with the
        // same way index. The first-free fill above gives way i = tag i.
        victim=dut.random_state[5:0];
        rd(32'h2000,mem['h800],4);
        rd(32'h2000,mem['h800],0);
        for(i=0;i<64;i=i+1)
            for(bank=0;bank<4;bank=bank+1)
                if(bank!=0 || i!=victim) begin
                    test_addr=32'h1000+i*64+bank*16;
                    rd(test_addr,mem[test_addr>>2],0);
                end
        // Reset invalidates all ways.
        @(negedge clk); reset=1;
        repeat(3) @(negedge clk);
        reset=0;
        rd(32'h104,32'h33333333,4);
        $display("PASS arm3_fetch: %0d checks",checks);
        $finish;
    end
    initial begin #2000000; $fatal(1,"global timeout"); end
endmodule
