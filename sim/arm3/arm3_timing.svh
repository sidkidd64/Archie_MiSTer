    integer timing_adds, timing_control;
    task run_timing(input integer adds, input integer control);
        integer n, sys_cycles, f_ticks, m_ticks, advances, fast, external_steps;
        integer executed_adds, executed_subs, branches, words, hits_start, fills_start;
        integer start_r0, steps_per_loop, useful, grants_start, slots_start, base_ticks, delta;
        begin
            if (adds < 1 || adds > 200 || (control != 0 && control != 3 && control != 7))
                $fatal(1,"Invalid timing case");
            rom[0]=32'he59ff000;
            rom[2]=32'h03800020;
            rom[8]=32'he3e02000;
            rom[9]=32'hee032f10;
            rom[10]=32'he3a02000 | control;
            rom[11]=32'hee022f10;
            rom[12]=32'he1a0e00f;
            rom[13]=32'he3a0f048;
            rom[14]=32'he3a0405a;
            rom[15]=32'heafffffe;
            if(full_frame && (video_mode==0 || control!=0 || !REAL_SDRAM))
                $fatal(1,"Use FULL_FRAME with SDRAM, display traffic and cache off");
            ram[17]=full_frame ? 32'd250000 : 32'd255;
            ram[18]=32'he51f100c;
            ram[19]=32'he3a00000;
            for(n=0;n<adds;n=n+1) ram[20+n]=32'he2800001;
            ram[20+adds]=32'he2511001;
            ram[21+adds]=32'h1a000000 | ((-adds-3) & 32'h00ffffff);
            ram[22+adds]=32'he1a0f00e;

            repeat(5) @(negedge clk);
            wait(ram_ready===1'b1);
            @(negedge clk); reset=0;
            while(cpu.u_execute.u_register_bank.r1!==(ram[17]-2)) @(negedge clk);
            if (cpu.cache_enable!==control[0] || cpu.cache_monitor!==control[2] ||
                cpu.u_execute.u_register_bank.r0!==2*adds || overlay!==0)
                $fatal(1,"Loop warm-up failed");
            start_r0=cpu.u_execute.u_register_bank.r0;
            hits_start=hit_count;
            fills_start=fill_count;
            sys_cycles=0; f_ticks=0; m_ticks=0; advances=0; words=0;
            executed_adds=0; executed_subs=0; branches=0; fast=0; external_steps=0;
            grants_start=dma_grants;
            slots_start=cpu.arm3_path.u_fetch.queue_slots;
            frame_start=1;
            while(full_frame ? !frame_end : cpu.u_execute.u_register_bank.r1!==32'd153) begin
                @(posedge clk);
                if(cpu.execute_address[25:19]!==7'd0) $fatal(1,"Loop outside logical RAM");
                sys_cycles=sys_cycles+1;
                if(cpu.arm3_path.u_fetch.f_tick) f_ticks=f_ticks+1;
                if(cpu.arm3_path.u_fetch.m_tick) m_ticks=m_ticks+1;
                if(cpu.arm3_path.u_fetch.retire_fast) fast=fast+1;
                if(cpu.arm3_path.u_fetch.retire_bus) external_steps=external_steps+1;
                if(stb && cyc && ack && !we) words=words+1;
                if(cpu.fetch_abort || we) $fatal(1,"Unexpected abort or write in timing loop");
                if(!cpu.fetch_stall) begin
                    advances=advances+1;
                    if(cpu.u_execute.reg_bank_wen[0]) executed_adds=executed_adds+1;
                    if(cpu.u_execute.reg_bank_wen[1]) executed_subs=executed_subs+1;
                    if(cpu.u_execute.execute && cpu.u_execute.i_pc_sel==2'd1) branches=branches+1;
                end
                @(negedge clk);
            end
            useful=executed_adds+executed_subs+branches;
            steps_per_loop=adds+4;
            $display("TIMING adds=%0d c2=%0d sys=%0d F=%0d M=%0d steps=%0d instructions=%0d reads=%0d mode=%0d bursts=%0d MIPS=%0.4f",
                     adds,control,sys_cycles,f_ticks,m_ticks,advances,useful,words,video_mode,dma_grants-grants_start,
                     42.0*useful/sys_cycles);
            if(full_frame) begin
                if(pixels_read!=640*480/(video_mode==25 ? 8 : video_mode==27 ? 2 : 1))
                    $fatal(1,"Wrong number of video bytes %0d",pixels_read);
                if(cpu.u_execute.u_register_bank.r0!==start_r0+executed_adds ||
                   cpu.u_execute.u_register_bank.r1!==ram[17]-2-executed_subs ||
                   executed_adds < executed_subs*adds || executed_adds>(executed_subs+1)*adds ||
                   branches<executed_subs || branches>executed_subs+1 || branches==0 ||
                   fast!=0 || external_steps!=advances || fill_count!=fills_start)
                    $fatal(1,"Incorrect register or CPU state at frame end");
                if(sys_cycles<700698 || sys_cycles>700704 ||
                   dma_grants-grants_start!=pixels_read/16+8)
                    $fatal(1,"Unexpected frame length or DMA count");
                $display("PASS full frame: mode=%0d bytes=%0d branches=%0d",video_mode,pixels_read,branches);
                $finish;
            end
            if(executed_adds!=100*adds || executed_subs!=100 || branches!=100 ||
               cpu.u_execute.u_register_bank.r0!==start_r0+100*adds)
                $fatal(1,"Wrong instruction mix or accumulator");
            if(advances!=100*steps_per_loop || advances!=fast+external_steps)
                $fatal(1,"Unexpected taken-branch cost");
            if(control[0]) begin
                if(words!=0 || external_steps!=0 || fill_count!=fills_start || hit_count-hits_start!=advances)
                    $fatal(1,"Warmed loop accessed external memory or missed cache");
                if(control[2] ? (m_ticks!=advances) : (f_ticks!=advances))
                    $fatal(1,"Warmed loop dropped a CPU enable");
                if(sys_cycles*(control[2] ? 8 : 25)!=42*advances)
                    $fatal(1,"Wrong average pace in warmed loop");
            end else begin
                if(fast!=0 || external_steps!=advances || words!=advances ||
                   m_ticks<=advances || fill_count!=fills_start)
                    $fatal(1,"Unexpected uncached bus pacing");
                base_ticks=100*(steps_per_loop+(steps_per_loop+3)/4);
                delta=m_ticks-base_ticks-5*(dma_grants-grants_start)
                      +cpu.arm3_path.u_fetch.queue_slots-slots_start;
                $display("MEMC base=%0d slots=%0d->%0d residual=%0d",base_ticks,slots_start,
                         cpu.arm3_path.u_fetch.queue_slots,delta);
                if(REAL_SDRAM && delta!==0)
                    $fatal(1,"MEMC accounting error of %0d ticks",delta);
            end
            if(video_mode!=0 && (dma_grants==grants_start || pixels_read==0))
                $fatal(1,"No video activity in timing test");
            while(cpu.u_execute.u_register_bank.r4!==32'h5a) @(negedge clk);
            if(cpu.u_execute.u_register_bank.r0!==255*adds || cpu.u_execute.u_register_bank.r1!==0)
                $fatal(1,"Wrong benchmark result after return");
            $display("PASS CPU timing: measured 100 taken branches and checked final return");
            $finish;
        end
    endtask
