// ARM3-compatible unified cache and fetch path for Archie_MiSTer.
// SPDX-License-Identifier: LGPL-2.1-or-later
//
// Experimental A3000/ARM3 upgrade. 4 KiB: four sets, 64 ways, four words
// per line. Tags use the CPU's virtual address, as on VL86C020.
// The data array is synchronous RAM; the next Amber address is looked up
// speculatively so consecutive cache hits can retire on consecutive F ticks.
// BUS transactions are individual Wishbone accesses, not Amber burst
// transactions: the existing MEMC adapter already performs SDRAM bursts.
//
// FCLK and MCLK are *clock enables*, averaging 25 and 8 MHz at 42 MHz.
// This is a timing approximation, not the original ARM3 bus-cycle model.
module arm3_fetch #(
    parameter SYS_MHZ = 42,
    parameter CPU_MHZ = 25,
    parameter MEM_MHZ = 8
)(
    input         i_clk,
    input         i_reset,
    input  [31:0] i_address,
    input  [31:0] i_address_nxt,
    input         i_address_valid,
    input  [31:0] i_write_data,
    input         i_write_enable,
    input  [3:0]  i_byte_enable,
    input         i_exclusive,
    input         i_translate,
    input         i_system_rdy,
    input         i_rom_overlay,
    input         i_cache_enable,
    input         i_cache_shared,
    input         i_cache_monitor,
    input         i_cache_flush,
    input         i_cache_config_flush,
    input  [31:0] i_cacheable_area,
    input  [31:0] i_updateable_area,
    input  [31:0] i_disruptive_area,
    output [31:0] o_read_data,
    output        o_fetch_stall,
    output        o_fetch_abort,
    output [31:0] o_wb_adr,
    output [31:0] o_wb_dat,
    output [3:0]  o_wb_sel,
    output        o_wb_we,
    output        o_wb_cyc,
    output        o_wb_stb,
    output        o_wb_tga,
    input  [31:0] i_wb_dat,
    input         i_wb_ack,
    input         i_wb_err
);
    localparam PHASE_WIDTH = $clog2(SYS_MHZ);
    reg [PHASE_WIDTH-1:0] fphase, mphase;
    wire f_tick = fphase >= SYS_MHZ-CPU_MHZ;
    wire m_tick = mphase >= SYS_MHZ-MEM_MHZ;
    wire core_tick = (i_cache_enable && !i_cache_monitor) ? f_tick : m_tick;
    always @(posedge i_clk) begin
        if (i_reset) begin
            fphase <= 0;
            mphase <= 0;
        end else begin
            fphase <= f_tick ? fphase + CPU_MHZ - SYS_MHZ : fphase + CPU_MHZ;
            mphase <= m_tick ? mphase + MEM_MHZ - SYS_MHZ : mphase + MEM_MHZ;
        end
    end

    localparam IDLE = 2'd0, BUS = 2'd1, NEXT_WORD = 2'd2, DONE = 2'd3;
    reg [1:0] state;

    // The MEMC's low ROM overlay must never be cached as logical RAM.
    // In this core only the high ROM window is actually backed by ROM.
    // Physical RAM, IOC and low ROM/VIDC/MEMC register windows bypass L1.
    wire logical_ram = i_address[31:25] == 0 &&
                       !(i_rom_overlay && i_address[24:19] == 0);
    wire high_rom = i_address[31:26] == 0 && i_address[25:23] == 3'b111;
    wire cacheable_read = i_cache_enable && !i_exclusive && !i_write_enable &&
                          (logical_ram || high_rom) && i_cacheable_area[i_address[25:21]];
    // Writes always go to MEMC first, even with a cache hit.
    // A logical RAM write updates a matching entry if CP15 permits it.
    wire updateable_write = i_write_enable && logical_ram &&
                           i_updateable_area[i_address[25:21]];
    wire scope_bit = !i_cache_shared && i_translate;

    reg [255:0] valid;
    reg [19:0] tag [0:255];  // VA[25:6]
    reg        tag_scope [0:255];

    // Prefetch the next address whenever the Amber pipeline advances.
    // A mode change or incorrect prediction causes a new lookup, not a hit.
    wire [31:0] lookup_address = o_fetch_stall ? i_address : i_address_nxt;
    // TEST5's critical path ran from Amber's ALU/address generation
    // through the late set select (over 1400 loads), a 4:1 tag mux,
    // comparison and way encoding to the M10K address. Keep all four
    // sets physically independent: compare and encode each bank in
    // parallel, read its own M10K, then select the registered bank output.
    // The logical 4 KiB, 4 sets x 64 ways, one-cycle hit path is unchanged.
    wire [5:0] bank_hit_way [0:3];
    wire [3:0] bank_hit;
    wire [31:0] bank_data [0:3];
    reg [5:0] q_bank_way [0:3];
    reg [3:0] q_bank_hit;
    reg [29:0] q_address;
    reg q_scope, q_valid;
    wire [1:0] q_set = q_address[3:2]; // original VA[5:4]
    wire [31:0] q_data = bank_data[q_set];
    wire [7:0] q_index = {q_set, q_bank_way[q_set]};
    wire q_hit = q_address[29:24] == 0 && q_bank_hit[q_set];
    wire lookup_ready = q_valid && q_address == i_address[31:2] && q_scope == scope_bit;
    wire cache_hit = lookup_ready && q_hit;

    genvar bank, w;
    generate for (bank=0; bank<4; bank=bank+1) begin: cam_bank
        wire [63:0] way_match;
        for (w=0; w<64; w=w+1) begin: cam_way
            localparam ENTRY = bank*64+w;
            // Each tag is statically addressed. No late 4:1 tag mux.
            assign way_match[w] = valid[ENTRY] &&
                                 tag[ENTRY] == lookup_address[25:6] &&
                                 tag_scope[ENTRY] == scope_bit;
        end
        assign bank_hit[bank] = |way_match;
        // Six balanced OR reductions encode the unique hit within a bank.
        assign bank_hit_way[bank] = {
            |way_match[63:32],
            |(way_match & 64'hffff0000ffff0000),
            |(way_match & 64'hff00ff00ff00ff00),
            |(way_match & 64'hf0f0f0f0f0f0f0f0),
            |(way_match & 64'hcccccccccccccccc),
            |(way_match & 64'haaaaaaaaaaaaaaaa)
        };
        always @(posedge i_clk) begin
            q_bank_way[bank] <= bank_hit_way[bank];
            q_bank_hit[bank] <= bank_hit[bank];
        end
    end endgenerate

    // Prefer invalid ways; when the set is full use pseudo-random replacement.
    reg [7:0] random_state;
    wire [63:0] free_way;
    genvar fw;
    generate for (fw=0; fw<64; fw=fw+1) begin: freeways
        assign free_way[fw] = !valid[{i_address[5:4],fw[5:0]}];
    end endgenerate
    // Balanced six-level first-free encoder instead of a 64-way chain.
    wire v5 = !(|free_way[31:0]);
    wire [31:0] free32 = v5 ? free_way[63:32] : free_way[31:0];
    wire v4 = !(|free32[15:0]);
    wire [15:0] free16 = v4 ? free32[31:16] : free32[15:0];
    wire v3 = !(|free16[7:0]);
    wire [7:0] free8 = v3 ? free16[15:8] : free16[7:0];
    wire v2 = !(|free8[3:0]);
    wire [3:0] free4 = v2 ? free8[7:4] : free8[3:0];
    wire v1 = !(|free4[1:0]);
    wire [1:0] free2 = v1 ? free4[3:2] : free4[1:0];
    wire v0 = !free2[0];
    wire [5:0] victim_way = (|free_way) ? {v5,v4,v3,v2,v1,v0} :
                                         random_state[5:0];

    reg [31:0] bus_address, bus_write_data;
    reg [3:0] bus_sel;
    reg bus_write, bus_translate;
    reg filling, write_hit;
    reg [7:0] fill_index, write_index;
    reg [1:0] beats;
    reg [31:0] response;
    reg response_error, swap_lock;
    reg disruptive_write;
    wire bus_ok = state == BUS && i_wb_ack && !i_wb_err;
    wire fill_write = bus_ok && filling;
    wire cache_write = bus_ok && bus_write && write_hit;
    wire data_we = fill_write || cache_write;
    wire [9:0] data_waddr = {filling ? fill_index : write_index, bus_address[3:2]};
    wire [31:0] data_wdata = filling ? i_wb_dat : bus_write_data;
    wire [3:0] data_wsel = filling ? 4'b1111 : bus_sel;
    wire flush_all = i_cache_flush || i_cache_config_flush ||
                     (state == BUS && (i_wb_ack || i_wb_err) &&
                      bus_write && disruptive_write);

    // Each physical data bank is 64 ways x 4 words = 256 x 32 bits.
    // Only the addressed bank is written; all four are read speculatively,
    // so the late VA[5:4] never participates in an M10K read address.
    // All four responses and the bank select are captured on the same
    // clock edge. Mixed-port read during write is don't-care: q_valid
    // is false during every write, as in the previous implementation.
    genvar db;
    generate for (db=0; db<4; db=db+1) begin: data_bank
        arm3_data_ram #(.ADDR_WIDTH(8)) cache_data_ram (
            .clk(i_clk), .raddr({bank_hit_way[db], lookup_address[3:2]}),
            .q(bank_data[db]), .waddr(data_waddr[7:0]), .d(data_wdata),
            .we(data_we && !i_reset && data_waddr[9:8] == db[1:0]),
            .byte_en(data_wsel)
        );
    end endgenerate
    always @(posedge i_clk) begin
        q_address <= lookup_address[31:2];
        q_scope <= scope_bit;
        q_valid <= !i_reset && !flush_all && !data_we;
    end

    wire hit_ready = state == IDLE && i_address_valid && cacheable_read && cache_hit;
    wire internal_ready = state == IDLE && !i_address_valid;
    // A completed external access advances on MCLK. Errors are pulsed only
    // when the CPU consumes the response (not when MEMC first asserts ERR).
    wire retire_bus = state == DONE && m_tick && i_system_rdy && !i_reset;
    wire retire_fast = (hit_ready || internal_ready) && core_tick &&
                       i_system_rdy && !i_reset;
    assign o_fetch_stall = !(retire_bus || retire_fast);
    assign o_fetch_abort = retire_bus && response_error;
    assign o_read_data = state == DONE ? response : q_data;

    assign o_wb_adr = bus_address;
    assign o_wb_dat = bus_write_data;
    assign o_wb_sel = bus_sel;
    assign o_wb_tga = bus_translate;
    assign o_wb_stb = state == BUS && !i_reset;
    assign o_wb_cyc = (state == BUS || swap_lock) && !i_reset;
    assign o_wb_we = state == BUS && bus_write && !i_reset;

    always @(posedge i_clk) begin
        if (i_reset) begin
            state <= IDLE;
            valid <= 0;
            random_state <= 8'h1;
            bus_address <= 0;
            bus_write_data <= 0;
            bus_sel <= 0;
            bus_write <= 0;
            bus_translate <= 0;
            filling <= 0;
            write_hit <= 0;
            fill_index <= 0;
            write_index <= 0;
            beats <= 0;
            response <= 0;
            response_error <= 0;
            swap_lock <= 0;
            disruptive_write <= 0;
        end else begin
            case (state)
                IDLE: begin
                    // Prepare the external access as soon as the address is ready.
                    // Retirement is still paced by MCLK (8 MHz); waiting for a
                    // second M tick before launch halves even sequential read
                    // throughput and starves CPU-side sound buffer rendering.
                    if (i_address_valid && i_system_rdy &&
                        (!cacheable_read || (lookup_ready && !q_hit)) &&
                        (!updateable_write || lookup_ready)) begin
                        state <= BUS;
                        bus_address <= cacheable_read ? {i_address[31:2],2'b00} : i_address;
                        bus_write_data <= i_write_data;
                        bus_sel <= i_write_enable ? i_byte_enable : 4'b1111;
                        bus_write <= i_write_enable;
                        bus_translate <= i_translate;
                        response_error <= 0;
                        filling <= cacheable_read;
                        beats <= 0;
                        fill_index <= {i_address[5:4],victim_way};
                        write_index <= q_index;
                        write_hit <= updateable_write && cache_hit;
                        // Conservative extra invalidation on physical writes,
                        // CAM remap and the MEMC configuration register. Pointer
                        // writes (including sound-buffer swaps) do not change
                        // the address map, so keep cache contents unless CP15
                        // explicitly marks the region disruptive.
                        disruptive_write <= i_disruptive_area[i_address[25:21]] ||
                            (i_address[31:26] == 0 &&
                            (i_address[25:24] == 2'b10 ||
                             i_address[25:23] == 3'b111 ||
                             (i_address[25:21] == 5'b11011 &&
                              i_address[19:17] == 3'b111)));
                        if (i_exclusive && !i_write_enable) swap_lock <= 1;
                        else if (!i_write_enable) swap_lock <= 0;
                        if (cacheable_read) begin
                            valid[{i_address[5:4],victim_way}] <= 0;
                            random_state <= {random_state[6:0],
                                random_state[7]^random_state[5]^random_state[4]^random_state[3]};
                        end
                    end else if (retire_fast) begin
                        // Never carry an abandoned SWP lock into another op.
                        swap_lock <= 0;
                    end
                end
                BUS: begin
                    if (i_wb_err) begin
                        response_error <= 1;
                        response <= 0;
                        state <= DONE;
                        swap_lock <= 0;
                    end else if (i_wb_ack) begin
                        if (!filling || beats == 0) response <= i_wb_dat;
                        if (filling && beats != 3) begin
                            beats <= beats + 1'b1;
                            bus_address[3:2] <= bus_address[3:2] + 1'b1;
                            state <= NEXT_WORD;
                        end else begin
                            state <= DONE;
                            if (filling) begin
                                tag[fill_index] <= bus_address[25:6];
                                tag_scope[fill_index] <= !i_cache_shared && bus_translate;
                                valid[fill_index] <= 1;
                            end
                            if (bus_write) swap_lock <= 0;
                        end
                    end
                end
                // Drop STB between words: MEMC's existing cache_test needs
                // an idle cycle to acknowledge a different address.
                NEXT_WORD: if (m_tick) state <= BUS;
                DONE: if (retire_bus) state <= IDLE;
            endcase
            if (flush_all) valid <= 0;
        end
    end
endmodule

// Parameterized 32-bit simple dual-port RAM, one-cycle synchronous read.
// Default 1024 words retains the standalone RAM regression; cache banks
// instantiate 256 words each.
// Hardware always instantiates the vendor block explicitly. The optional
// portable model is used only by the standalone Icarus test suite.
module arm3_data_ram #(parameter ADDR_WIDTH = 10) (
    input clk,
    input [ADDR_WIDTH-1:0] raddr,
    output [31:0] q,
    input [ADDR_WIDTH-1:0] waddr,
    input [31:0] d,
    input we,
    input [3:0] byte_en
);
`ifdef ARM3_PORTABLE_SIM
    reg [31:0] data_ram [0:(1<<ADDR_WIDTH)-1];
    reg [31:0] q_sim;
    integer b;
    always @(posedge clk) begin
        q_sim <= data_ram[raddr];
        if (we)
            for (b=0; b<4; b=b+1)
                if (byte_en[b]) data_ram[waddr][8*b +: 8] <= d[8*b +: 8];
    end
    assign q = q_sim;
`else
    // Isolate tristate defaults in the vendor simulation model from the
    // clock/control outputs of testbenches using Icarus Verilog.
    wire ram_clk = clk;
    wire ram_we = we;
    wire [3:0] ram_byte_en = byte_en;
    altsyncram #(
        .operation_mode("DUAL_PORT"),
        .intended_device_family("Cyclone V"),
        .ram_block_type("M10K"),
        .lpm_type("altsyncram"),
        .width_a(32), .widthad_a(ADDR_WIDTH), .numwords_a(1<<ADDR_WIDTH),
        .width_b(32), .widthad_b(ADDR_WIDTH), .numwords_b(1<<ADDR_WIDTH),
        .width_byteena_a(4), .width_byteena_b(1), .byte_size(8),
        .address_reg_b("CLOCK0"), .rdcontrol_reg_b("CLOCK0"),
        .outdata_reg_b("UNREGISTERED"),
        .clock_enable_input_a("BYPASS"), .clock_enable_input_b("BYPASS"),
        .clock_enable_output_b("BYPASS"),
        .read_during_write_mode_mixed_ports("DONT_CARE"),
        .power_up_uninitialized("TRUE")
    ) ram (
        .clock0(ram_clk), .clock1(1'b1),
        .address_a(waddr), .data_a(d), .wren_a(ram_we), .byteena_a(ram_byte_en),
        .address_b(raddr), .q_b(q), .rden_b(1'b1),
        .rden_a(1'b1), .q_a(), .data_b(32'b0), .wren_b(1'b0), .byteena_b(1'b1),
        .clocken0(1'b1), .clocken1(1'b1), .clocken2(1'b1), .clocken3(1'b1),
        .aclr0(1'b0), .aclr1(1'b0), .addressstall_a(1'b0), .addressstall_b(1'b0),
        .eccstatus()
    );
`endif
endmodule
