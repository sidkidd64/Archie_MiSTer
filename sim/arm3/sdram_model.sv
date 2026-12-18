`timescale 1ns/1ps
// Small command/data model: BL8 wrap, CAS latency 3, byte masks, four
// banks, low four row bits. Electrical timing/retention are not modeled.
module arm3_sdram_model(
    input sd_clk, input [12:0] sa, input [1:0] ba,dqm,
    input cs,ras,cas,wen, inout [15:0] dq
);
    // Small bank/row memory, deliberately different patterns per bank and row.
    reg [15:0] mem[0:32767];
    reg [3:0] row[0:3];
    reg [15:0] data_out;
    reg drive=0;
    assign dq = drive ? data_out : 16'bz;
    integer read_delay=0, read_left=0, read_base=0, read_offset=0;
    integer writes=0, reads=0, activates=0, refreshes=0, idx, i;
    wire [3:0] cmd={cs,ras,cas,wen};
    always @(negedge sd_clk) begin
        drive=0;
        if (read_delay>0) read_delay=read_delay-1;
        if (read_delay==0 && read_left>0) begin
            data_out=mem[read_base+read_offset];
            drive=1;
            read_offset=(read_offset+1)%8;
            read_left=read_left-1;
        end
        case (cmd)
            4'b0011: begin
                row[ba]=sa[3:0];
                activates=activates+1;
            end
            4'b0101: begin
                if(read_left!=0) $fatal(1,"overlapping SDRAM read bursts");
                read_base={ba,row[ba],sa[8:3],3'b000};
                read_offset=sa[2:0];
                read_delay=3;
                read_left=8;
                reads=reads+1;
            end
            4'b0100: begin
                idx={ba,row[ba],sa[8:0]};
                if(!dqm[0]) mem[idx][7:0]=dq[7:0];
                if(!dqm[1]) mem[idx][15:8]=dq[15:8];
                writes=writes+1;
            end
            4'b0001: refreshes=refreshes+1;
        endcase
    end

endmodule

// Only the SDRAM clock pin uses this primitive; no need for a vendor model
// in the portable run. The test samples commands on the actual falling edge.
`ifdef ARM3_PORTABLE_SIM
module altddio_out #(
    parameter extend_oe_disable="OFF", intended_device_family="Cyclone V",
    invert_output="OFF", lpm_hint="UNUSED", lpm_type="altddio_out",
    oe_reg="UNREGISTERED", power_up_high="OFF", width=1
)(
    input [width-1:0] datain_h,datain_l,
    input outclock,aclr,aset,oe,outclocken,sclr,sset,
    output [width-1:0] dataout
);
    assign dataout=outclock?datain_h:datain_l;
endmodule
`endif
