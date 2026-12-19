`timescale 1ns/1ps
module tb_arm3_register_bank;
    reg clk=0;
    always #5 clk=~clk;
    reg reset=1, stall=0, pc_wen=0, user_load=0, user_store=0;
    reg [1:0] mode=3, write_mode=3;
    reg [3:0] rm_sel=0, rn_sel=0, rds_sel=0, flags=4'hb;
    reg irq_mask=1, firq_mask=0;
    reg [14:0] wen=0;
    reg [23:0] pc_in=24'h123456;
    reg [31:0] wdata=0;
    wire [31:0] rm,rn,rs,rd,pc;
    reg [31:0] model[0:3][0:14];
    reg [23:0] model_pc=0;
    integer checks=0;
    function [3:0] onehot(input [1:0] m);
        case(m)
            0: onehot=4'b0001;
            1: onehot=4'b0100;
            2: onehot=4'b0010;
            3: onehot=4'b1000;
        endcase
    endfunction
    function integer bank(input integer m, input integer r);
        bank = (r < 8 || (r < 13 && m != 1)) ? 0 : m;
    endfunction
    a23_register_bank dut(
        .i_clk(clk),.i_reset(reset),.i_fetch_stall(stall),
        .i_mode_idec(write_mode),.i_mode_exec(mode),
`ifndef BASELINE
        .i_mode_exec_oh(onehot(mode)),
`endif
        .i_mode_rds_exec(onehot(user_store ? 2'b00 : mode)),
        .i_user_mode_regs_load(user_load),
        .i_firq_not_user_mode(!user_load && write_mode==1),
        .i_rm_sel(rm_sel),.i_rds_sel(rds_sel),.i_rn_sel(rn_sel),
        .i_pc_wen(pc_wen),.i_reg_bank_wen(wen),.i_pc(pc_in),.i_reg(wdata),
        .i_status_bits_flags(flags),.i_status_bits_irq_mask(irq_mask),
        .i_status_bits_firq_mask(firq_mask),.o_rm(rm),.o_rn(rn),
        .o_rs(rs),.o_rd(rd),.o_pc(pc)
    );
    function [31:0] expected(input integer m, input integer r, input integer port_id);
        if(r!=15) expected=model[bank(m,r)][r];
        else if(port_id==0) expected={flags,irq_mask,firq_mask,model_pc,mode};
        else if(port_id==3) expected={flags,irq_mask,firq_mask,pc_in,mode};
        else expected={6'b0,model_pc,2'b0};
    endfunction
    task check;
        integer rs_mode;
        begin
            #1;
            rs_mode=user_store ? 0 : mode;
            if(rm !== expected(mode,rm_sel,0) || rn !== expected(mode,rn_sel,1) ||
               rs !== expected(rs_mode,rds_sel,2) || rd !== expected(rs_mode,rds_sel,3) ||
               pc !== {6'b0,model_pc,2'b0})
                $fatal(1,"regbank mismatch mode=%d rM=%d rN=%d rDS=%d user=%d",mode,rm_sel,rn_sel,rds_sel,user_store);
            checks=checks+5;
        end
    endtask
    task write_reg(input integer m, input integer r, input [31:0] value, input bit usr, input bit stop);
        begin
            @(negedge clk);
            write_mode=m; user_load=usr; stall=stop; wdata=value; wen=15'b1<<r;
            @(posedge clk); #1;
            if(!stop) model[bank(usr ? 0 : m,r)][r]=value;
            @(negedge clk); wen=0; stall=0; user_load=0;
        end
    endtask
    task sweep;
        integer m,u,a,b,c;
        begin
            for(m=0;m<4;m=m+1)
                for(u=0;u<2;u=u+1)
                    for(a=0;a<16;a=a+1)
                        for(b=0;b<16;b=b+1) begin
                            @(negedge clk);
                            mode=m; user_store=u; rm_sel=a; rn_sel=b; rds_sel=(a+b)%16;
                            flags=(a^b); irq_mask=a[0]; firq_mask=b[0];
                            check;
                        end
        end
    endtask
    integer m,r;
    initial begin
        for(m=0;m<4;m=m+1)
            for(r=0;r<15;r=r+1) model[m][r]=32'hdeadbeef;
        repeat(2) @(negedge clk);
        reset=0;
        sweep;
        for(m=0;m<4;m=m+1)
            for(r=0;r<15;r=r+1) write_reg(m,r,32'h5aa50000|(m<<8)|r,0,0);
        @(negedge clk); pc_wen=1;
        @(posedge clk); #1; model_pc=pc_in;
        @(negedge clk); pc_wen=0; pc_in=24'h97531a;
        sweep;
        for(r=8;r<15;r=r+1) begin
            write_reg(1,r,32'hf00d0000|r,1,0);
            write_reg(3,r,32'hbad00000|r,0,1);
        end
        sweep;
        $display("PASS register bank: %0d operand/PC checks, all CPU modes and user-bank overrides",checks);
        $finish;
    end
endmodule
