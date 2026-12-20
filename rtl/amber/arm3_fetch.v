// SPDX-License-Identifier: LGPL-2.1-or-later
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
    input         i_video_burst,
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

    wire logical_ram = i_address[31:25] == 0 &&
                       !(i_rom_overlay && i_address[24:19] == 0);
    wire high_rom = i_address[31:26] == 0 && i_address[25:23] == 3'b111;
    wire cacheable_read = i_cache_enable && !i_exclusive && !i_write_enable &&
                          (logical_ram || high_rom) && i_cacheable_area[i_address[25:21]];
    wire updateable_write = i_write_enable && logical_ram &&
                           i_updateable_area[i_address[25:21]];
    wire scope_bit = !i_cache_shared && i_translate;

    reg [255:0] valid;
    reg [19:0] tag [0:255];
    reg        tag_scope [0:255];

    wire [31:0] lookup_address = o_fetch_stall ? i_address : i_address_nxt;
    wire [1:0] lookup_set = lookup_address[5:4];
    wire [63:0] way_match;
    genvar w;
    generate for (w=0; w<64; w=w+1) begin: cam
        wire [7:0] entry_index = {lookup_set,w[5:0]};
        assign way_match[w] = valid[entry_index] &&
                          tag[entry_index] == lookup_address[25:6] &&
                          tag_scope[entry_index] == scope_bit &&
                          lookup_address[31:26] == 0;
    end endgenerate
    reg [5:0] hit_way;
    integer j;
    always @* begin
        hit_way = 0;
        for (j=0; j<64; j=j+1)
            if (way_match[j]) hit_way = hit_way | j[5:0];
    end
    wire [7:0] lookup_index = {lookup_set, hit_way};
    wire [9:0] read_index = {lookup_index, lookup_address[3:2]};
    wire [31:0] q_data;
    reg [29:0] q_address;
    reg q_scope, q_valid, q_hit;
    reg [7:0] q_index;
    wire lookup_ready = q_valid && q_address == i_address[31:2] && q_scope == scope_bit;
    wire cache_hit = lookup_ready && q_hit;

    reg [7:0] random_state;
    wire [63:0] free_way;
    genvar fw;
    generate for (fw=0; fw<64; fw=fw+1) begin: freeways
        assign free_way[fw] = !valid[{i_address[5:4],fw[5:0]}];
    end endgenerate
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

    arm3_data_ram cache_data_ram (
        .clk(i_clk), .raddr(read_index), .q(q_data),
        .waddr(data_waddr), .d(data_wdata),
        .we(data_we && !i_reset), .byte_en(data_wsel)
    );
    always @(posedge i_clk) begin
        q_address <= lookup_address[31:2];
        q_scope <= scope_bit;
        q_index <= lookup_index;
        q_hit <= |way_match;
        q_valid <= !i_reset && !flush_all && !data_we;
    end

    wire hit_ready = state == IDLE && i_address_valid && cacheable_read && cache_hit;
    wire internal_ready = state == IDLE && !i_address_valid;
    wire start_bus = state == IDLE && i_address_valid && i_system_rdy &&
                     (!cacheable_read || (lookup_ready && !q_hit)) &&
                     (!updateable_write || lookup_ready);
    wire ram_request = logical_ram || i_address[31:24] == 8'h02;
    wire start_ram = start_bus && ram_request;
    reg ram_active, ram_stream;
    wire sequential = ram_stream && bus_address[25:4] == i_address[25:4] &&
                      i_address[3:2] != 0 && i_address[3:2] == bus_address[3:2]+2'd1 &&
                      bus_write == i_write_enable && bus_translate == i_translate &&
                      !i_exclusive && !cacheable_read;
    wire [2:0] cost = cacheable_read ? 3'd5 : sequential ? 3'd1 : 3'd2;
    localparam [5:0] SLOT_BIAS = 6'd2;
    reg [5:0] queue_slots, cpu_slots;
    wire [5:0] queue_base = (ram_stream || ram_active || queue_slots > SLOT_BIAS) ?
                            queue_slots : SLOT_BIAS;
    wire [6:0] booked = {1'b0,queue_base} + (start_ram ? cost : 3'd0) +
                        (i_video_burst ? 7'd5 : 7'd0);
    wire [6:0] target = {1'b0,(sequential ? cpu_slots : queue_base)} + cost;
    wire slot_ready = cpu_slots <= SLOT_BIAS || (m_tick && cpu_slots == SLOT_BIAS+1'b1);
    wire ram_ready = slot_ready && (m_tick || (!bus_write && !filling));
    wire retire_bus = state == DONE && i_system_rdy && !i_reset &&
                      (ram_active && !response_error ? ram_ready : m_tick);
    always @(posedge i_clk) begin
        if (i_reset) begin
            ram_active <= 0;
            ram_stream <= 0;
            queue_slots <= SLOT_BIAS;
            cpu_slots <= SLOT_BIAS;
        end else begin
            if (booked[6]) queue_slots <= 6'd63;
            else if (m_tick && (booked > SLOT_BIAS || start_ram || ram_active) && booked != 0)
                queue_slots <= booked[5:0] - 1'b1;
            else queue_slots <= booked[5:0];
            if (start_ram) begin
                cpu_slots <= target[6] ? 6'd63 : target[5:0] - m_tick;
                ram_active <= 1;
                ram_stream <= !cacheable_read && !i_exclusive;
            end else if (ram_active) begin
                if (m_tick && cpu_slots != 0) cpu_slots <= cpu_slots - 1'b1;
                if (retire_bus) begin
                    ram_active <= 0;
                    if (response_error) ram_stream <= 0;
                end
            end else ram_stream <= 0;
        end
    end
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
                    if (start_bus) begin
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
                NEXT_WORD: if (m_tick) state <= BUS;
                DONE: if (retire_bus) state <= IDLE;
            endcase
            if (flush_all) valid <= 0;
        end
    end
endmodule

module arm3_data_ram (
    input clk,
    input [9:0] raddr,
    output [31:0] q,
    input [9:0] waddr,
    input [31:0] d,
    input we,
    input [3:0] byte_en
);
`ifdef ARM3_PORTABLE_SIM
    reg [31:0] data_ram [0:1023];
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
    wire ram_clk = clk;
    wire ram_we = we;
    wire [3:0] ram_byte_en = byte_en;
    altsyncram #(
        .operation_mode("DUAL_PORT"),
        .intended_device_family("Cyclone V"),
        .ram_block_type("M10K"),
        .lpm_type("altsyncram"),
        .width_a(32), .widthad_a(10), .numwords_a(1024),
        .width_b(32), .widthad_b(10), .numwords_b(1024),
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
