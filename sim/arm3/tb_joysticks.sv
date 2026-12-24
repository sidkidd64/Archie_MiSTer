`timescale 1ns/1ps
// Exercise both builds through the actual I/O address decode, latches, IOC,
// interrupt controller and CPU read mux. The test drives the CPU bus in
// place of Amber. Video, floppy and IDE are omitted (-i in run.sh).
module tb_joysticks #(parameter ARM3_MODE = 1);
    reg clk = 0, reset = 1, cyc = 0, we = 0, supervisor = 1;
    reg [31:0] addr = 0, data = 0;
    reg [5:0] p1 = 0, p2 = 0; // MiSTer F2, F1, U, D, L, R
    integer checks = 0;
    always #5 clk = !clk;

    localparam CTRL = 32'h03200000, STATUS = 32'h03200010,
               REQUEST = 32'h03200014, MASK = 32'h03200018,
               PRINT = 32'h03350010, ACORN = 32'h03350078,
               RTFM = 32'h033a0000;
    wire mem_stb;
    archimedes_top #(.CLKCPU(42000000), .ARM3_MODE(ARM3_MODE)) dut (
        .CLKCPU_I(clk), .RESET_I(reset), .MEM_ACK_I(mem_stb),
        .MEM_STB_O(mem_stb), .MEM_DAT_I(32'd0), .I2C_DIN(1'b1),
        .KBD_IN_STROBE(1'b0), .KBD_IN_DATA(8'd0), .RESET_VIDEO_CPU_I(reset),
        .JOYSTICK0(p1), .JOYSTICK1(p2)
    );

    task automatic write_byte(input [31:0] a, input [7:0] v);
        begin
            // Only D23:16 should reach an 8-bit IOC peripheral.
            addr = a; data = {8'ha5, v, 16'h5a55}; we = 1; cyc = 1;
            @(negedge clk);
            while (dut.cpu_ack !== 1'b1) @(negedge clk);
            @(negedge clk);
            cyc = 0; we = 0;
            @(negedge clk);
        end
    endtask

    task automatic check_byte(input [31:0] a, input [7:0] mask, expected);
        begin
            addr = a; cyc = 1; we = 0;
            @(negedge clk);
            while (dut.cpu_ack !== 1'b1) @(negedge clk);
            if ((dut.cpu_dat_i[7:0] & mask) !== expected)
                $fatal(1,"addr %h pads %h/%h select %h got %h mask %h expected %h",
                       a, p1, p2, dut.printer_select, dut.cpu_dat_i, mask, expected);
            checks = checks + 1;
            @(negedge clk);
            cyc = 0;
            @(negedge clk);
        end
    endtask

    task automatic printer(input busy, input ack_n);
        begin
            check_byte(STATUS, 8'h01, busy);
            check_byte(CTRL, 8'h40, ack_n ? 8'h40 : 8'h00);
        end
    endtask

    // Independent lookup tables indexed by the MiSTer button number.
    reg [7:0] acorn_bit[0:5], rtfm2_bit[0:5], row[0:5];
    integer i, j;
    initial begin
        #10000000;
        $fatal(1,"Timeout waiting for bus at %h",addr);
    end
    initial begin
        force dut.cpu_address = addr;
        force dut.cpu_dat_o = data;
        force dut.cpu_cyc = cyc;
        force dut.cpu_stb = cyc;
        force dut.cpu_we = we;
        force dut.cpu_spvmd = supervisor;
        force dut.cpu_sel = 4'hf;
        force dut.vid_flybk = 1'b1;
        force dut.vid_req = 1'b0;
        force dut.cur_req = 1'b0;
        force dut.snd_req = 1'b0;
        acorn_bit[0]=8; acorn_bit[1]=4; acorn_bit[2]=2;
        acorn_bit[3]=1; acorn_bit[4]=16; acorn_bit[5]=0;
        rtfm2_bit[0]=8; rtfm2_bit[1]=32; rtfm2_bit[2]=64;
        rtfm2_bit[3]=128; rtfm2_bit[4]=16; rtfm2_bit[5]=0;
        row[0]=8'hf7; row[1]=8'hfb; row[2]=8'hfd;
        row[3]=8'hfe; row[4]=8'hef; row[5]=8'hbf;
        repeat (4) @(negedge clk);
        reset = 0;
        printer(0,1);
        check_byte(STATUS, 8'h04, 0);

        // RTFM identification touches the two unused offsets and writes
        // Econet commands. Neither write may change the live inputs.
        write_byte(RTFM, 8'hf8);
        write_byte(RTFM+4, 8'h7f);
        check_byte(RTFM, 255, 255);
        check_byte(RTFM+12, 255, 255);
        check_byte(RTFM+4, 255, ARM3_MODE ? 0 : 255);
        check_byte(RTFM+8, 255, ARM3_MODE ? 0 : 255);
        check_byte(32'h031a0004, 255, 255); // IOC OE absent
        check_byte(32'h033b0004, 255, 255); // serial, not Econet
        for (i=0; i<6; i=i+1) begin
            p1 = 1 << i; p2 = 0;
            check_byte(ACORN, 255, 8'h7f ^ acorn_bit[i]);
            check_byte(ACORN+4, 255, 8'h7f);
            check_byte(RTFM+4, 255, ARM3_MODE ? (p1 & 31) : 255);
            check_byte(RTFM+8, 255, ARM3_MODE ? 0 : 255);
            for (j=0; j<6; j=j+1) begin
                write_byte(PRINT, row[j]);
                printer(ARM3_MODE && (i==j), 1);
            end
            p2 = 1 << i; p1 = 0;
            check_byte(ACORN+4, 255, 8'h7f ^ acorn_bit[i]);
            check_byte(RTFM+4, 255, ARM3_MODE ? 0 : 255);
            check_byte(RTFM+8, 255, ARM3_MODE ? rtfm2_bit[i] : 255);
            for (j=0; j<6; j=j+1) begin
                write_byte(PRINT, row[j]);
                printer(0, !(ARM3_MODE && (i==j)));
            end
        end

        // Two diagonals, opposite port order, chords, and all 256 masks.
        p1=6'h19; p2=6'h26;
        check_byte(RTFM+4, 255, ARM3_MODE ? 8'h19 : 255);
        check_byte(RTFM+8, 255, ARM3_MODE ? 8'h60 : 255);
        for (i=0; i<256; i=i+1) begin
            write_byte(PRINT, i);
            printer(ARM3_MODE && ((i & 8'h39) != 8'h39),
                    !ARM3_MODE || ((i & 8'h66) == 8'h66));
        end
        p1 = 0; p2 = 0;
        write_byte(PRINT, 8'hff);
        write_byte(32'h032d0010, 0); // wrong access speed
        write_byte(32'h03150010, 0); // OE absent
        check_byte(PRINT, 255, 255); // write-only
        printer(0,1);
        supervisor = 0;
        addr = PRINT; we = 1; cyc = 1; data = 0;
        repeat (3) @(negedge clk);
        addr = RTFM+4; we = 0; #1;
        if (dut.rtfm_en !== 0) $fatal(1,"user-mode RTFM access");
        @(negedge clk); cyc = 0; supervisor = 1;
        @(negedge clk);
        printer(0,1);

        // IRQ A: /ACK falling edge sticks, BUSY follows the level.
        write_byte(REQUEST, 5);
        check_byte(STATUS, 5, 0);
        write_byte(PRINT, 8'hdf); // probe the adapter, even with no pads
        printer(ARM3_MODE != 0, ARM3_MODE == 0);
        check_byte(STATUS, 5, ARM3_MODE ? 5 : 0);
        check_byte(REQUEST, 5, 0);
        if (dut.cpu_irq !== 0) $fatal(1,"masked IRQ");
        write_byte(MASK, 5);
        check_byte(REQUEST, 5, ARM3_MODE ? 5 : 0);
        if (dut.cpu_irq !== (ARM3_MODE != 0)) $fatal(1,"unmasked IRQ");
        write_byte(REQUEST, 5);
        check_byte(STATUS, 5, ARM3_MODE ? 1 : 0);
        write_byte(PRINT, 8'hef);
        printer(0,1);
        check_byte(STATUS, 5, 0);
        if (dut.cpu_irq !== 0) $fatal(1,"IRQ failed to drop");
        p2 = 16; printer(0, ARM3_MODE == 0);
        p2 = 0; printer(0,1);
        check_byte(STATUS, 5, ARM3_MODE ? 4 : 0);
        write_byte(REQUEST, 4);
        check_byte(STATUS, 5, 0);
        // A button can change while software acknowledges an unrelated
        // interrupt. Both printer inputs must still be sampled on that cycle.
        p2 = 16;
        write_byte(REQUEST, 8'h08);
        check_byte(STATUS, 5, ARM3_MODE ? 4 : 0);
        p2 = 0;
        write_byte(REQUEST, 4);
        check_byte(STATUS, 5, 0);
        p1 = 16; printer(ARM3_MODE != 0,1);
        write_byte(PRINT, 0);
        reset = 1; repeat (3) @(negedge clk); reset = 0;
        printer(0,1);
        check_byte(STATUS, 5, 0);
        check_byte(MASK, 255, 0);
        $display("PASS joysticks ARM3_MODE=%0d: %0d bus reads, masks, IRQ, reset", ARM3_MODE, checks);
        $finish;
    end
endmodule
