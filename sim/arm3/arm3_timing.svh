    integer timing_adds, timing_control;
    task run_timing(input integer adds, input integer control);
        integer n, sys_cycles, f_ticks, m_ticks, advances, fast, external_steps;
        integer executed_adds, executed_subs, branches, words, hits_start, fills_start;
        integer start_r0, steps_per_loop, useful, m_wait;
        begin
            if (adds < 1 || adds > 200 || (control != 0 && control != 3 && control != 7))
                $fatal(1,"Invalid timing case");
            rom[0]=32'he59ff000;
            rom[2]=32'h03800020;
            rom[8]=32'he3e02000;
            rom[9]=32'hee032f10;
            rom[10]=32'he3a02000 | control;
            rom[11]=32'hee022f10;
            rom[12]=32'heb000004;
            rom[13]=32'he3a0405a;
            rom[14]=32'heafffffe;
            rom[17]=32'd255;
            rom[18]=32'he51f100c;
            rom[19]=32'he3a00000;
            for(n=0;n<adds;n=n+1) rom[20+n]=32'he2800001;
            rom[20+adds]=32'he2511001;
            rom[21+adds]=32'h1a000000 | ((-adds-3) & 32'h00ffffff);
            rom[22+adds]=32'he1a0f00e;

            repeat(5) @(negedge clk);
            wait(ram_ready===1'b1);
            @(negedge clk); reset=0;
            while(cpu.u_execute.u_register_bank.r1!==32'd253) @(negedge clk);
            if (cpu.cache_enable!==control[0] || cpu.cache_monitor!==control[2] ||
                cpu.u_execute.u_register_bank.r0!==2*adds || overlay!==0)
                $fatal(1,"Loop warm-up failed");
            start_r0=cpu.u_execute.u_register_bank.r0;
            hits_start=hit_count;
            fills_start=fill_count;
            sys_cycles=0; f_ticks=0; m_ticks=0; advances=0; words=0;
            executed_adds=0; executed_subs=0; branches=0; fast=0; external_steps=0; m_wait=0;
            while(cpu.u_execute.u_register_bank.r1!==32'd153) begin
                @(posedge clk);
                sys_cycles=sys_cycles+1;
                if(cpu.arm3_path.u_fetch.f_tick) f_ticks=f_ticks+1;
                if(cpu.arm3_path.u_fetch.m_tick) begin
                    m_ticks=m_ticks+1;
                    if(cpu.fetch_stall) m_wait=m_wait+1;
                end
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
            $display("TIMING adds=%0d c2=%0d sys=%0d F=%0d M=%0d steps=%0d instructions=%0d reads=%0d M_stalls=%0d MIPS=%0.4f",
                     adds,control,sys_cycles,f_ticks,m_ticks,advances,useful,words,m_wait,
                     42.0*useful/sys_cycles);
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
            end else if(fast!=0 || external_steps!=advances || words!=advances ||
                        advances+m_wait!=m_ticks || m_wait==0 || fill_count!=fills_start)
                $fatal(1,"Unexpected uncached bus pacing");
            while(cpu.u_execute.u_register_bank.r4!==32'h5a) @(negedge clk);
            if(cpu.u_execute.u_register_bank.r0!==255*adds || cpu.u_execute.u_register_bank.r1!==0)
                $fatal(1,"Wrong benchmark result after return");
            $display("PASS CPU timing: measured 100 taken branches and checked final return");
            $finish;
        end
    endtask
