`timescale 1ns / 1ps
/* vidc_audio.v

 Copyright (c) 2015, Stephen J. Leary
 All rights reserved.
 
 Redistribution and use in source and binary forms, with or without
 modification, are permitted provided that the following conditions are met:
     * Redistributions of source code must retain the above copyright
 *       notice, this list of conditions and the following disclaimer.
 *     * Redistributions in binary form must reproduce the above copyright
 *       notice, this list of conditions and the following disclaimer in the
 *       documentation and/or other materials provided with the distribution.
 *     * Neither the name of the <organization> nor the
 *       names of its contributors may be used to endorse or promote products
 *       derived from this software without specific prior written permission.
 * 
 * THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND
 * ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
 * WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
 * DISCLAIMED. IN NO EVENT SHALL <COPYRIGHT HOLDER> BE LIABLE FOR ANY
 * DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
 * (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
 * LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND
 * ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
 * (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
 * SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
 */
// altera message_off 10030
 
module vidc_audio
(
	// cpu side - used to write registers
	input             cpu_clk, // cpu clock
	input             cpu_wr, // write to video register.
	input [31:0]      cpu_data, // data to write (data bus).

	// audio/data side of the bus
	input             aud_clk,
	input             aud_ce,
	input             aud_rst,
	input [7:0]       aud_data,
	output reg        aud_en,

	// actual audio out signal
	output reg [15:0] aud_right,
	output reg [15:0] aud_left
);
 
localparam  SOUND_SAMFREQ   = 4'b1100;
localparam  SOUND_REGISTERS = 5'b01100;   

reg [2:0] channel;
reg [2:0] vidc_sir[0:7];
reg [8:0] vidc_sfr;

// 1mhz pulse counter.
reg [7:0] aud_delay_count;

always @(posedge cpu_clk) begin
	if (cpu_wr) begin 

		if ({cpu_data[31:29],cpu_data[25:24]} == SOUND_REGISTERS) begin
			$display("Writing the stereo image registers: 0x%08x", cpu_data);
			vidc_sir[cpu_data[28:26] - 1'd1] <= cpu_data[2:0];
		end

		if (cpu_data[31:28] == SOUND_SAMFREQ) begin
			$display("VIDC SFR: %x", cpu_data[7:0]);
			if (cpu_data[8]) begin
				vidc_sfr <= cpu_data[8:0];
			end
		end
	end
end


function [15:0] mu2lin;
	input [7:0] value;
	begin
		mu2lin = 16'hFF << value[7:5];
		mu2lin = {4'b0000, mu2lin[15:8], 4'b0000} + ({12'd0,value[4:1]} << value[7:5]);
		if(value[0]) mu2lin = 16'd0 - mu2lin;
	end
endfunction


always @(posedge aud_clk) begin : block
	reg [15:0] data,al,ar;
	reg ce_d;

	ce_d <= 0;

	if (aud_rst | ~vidc_sfr[8]) begin
		channel <= 0;
		aud_en <= 0;
		aud_delay_count <= 8'hFF;
		ce_d <= 0;
		al <= 0;
		ar <= 0;
		aud_left <= 0;
		aud_right <= 0;
	end
	else if (aud_ce) begin
		aud_en <= 0;
		aud_delay_count <= aud_delay_count - 1'd1;
		if (aud_delay_count == 8'd0) begin
			ce_d <= aud_ce;
			data <= mu2lin(aud_data);
			aud_en <= 1'b1;
			aud_delay_count <= vidc_sfr[7:0];
			if(!channel) begin
				aud_right <= ar;
				aud_left  <= al;
				ar <= 0;
				al <= 0;
			end
		end
	end
	else if(ce_d) begin
		channel <= channel + 1'd1;
		case(vidc_sir[channel])
			1: begin
					al <= $signed(al) + $signed(data);
				end
			2: begin
					al <= $signed(al) + $signed(data[15:1]) + $signed(data[15:2]);
					ar <= $signed(ar) + $signed(data[15:2]);
				end
			3: begin
					al <= $signed(al) + $signed(data[15:1]) + $signed(data[15:3]);
					ar <= $signed(ar) + $signed(data[15:1]) - $signed(data[15:3]);
				end
			4: begin
					al <= $signed(al) + $signed(data[15:1]);
					ar <= $signed(ar) + $signed(data[15:1]);
				end
			5: begin
					al <= $signed(al) + $signed(data[15:1]) - $signed(data[15:3]);
					ar <= $signed(ar) + $signed(data[15:1]) + $signed(data[15:3]);
				end
			6: begin
					al <= $signed(al) + $signed(data[15:2]);
					ar <= $signed(ar) + $signed(data[15:1]) + $signed(data[15:2]);
				end
			7: begin
					ar <= $signed(ar) + $signed(data);
				end
		endcase
	end
end

endmodule

// ARM3 candidate: the FIFO returns a registered byte one audio clock after
// a read enable. Request the byte at its sample tick and mix it only when
// rd_valid arrives. The old mixer mixed the previous byte into the current
// stereo-image slot (rotating voices, especially audible with muted slots).
// CPU and audio clocks are the same clk_sys on Archie; the VIDC sample rate
// divider and logarithmic sample/stereo coefficients are kept unchanged.
module vidc_audio_aligned (
    input             cpu_clk,
    input             cpu_wr,
    input      [31:0] cpu_data,
    input             aud_clk,
    input             aud_ce,
    input             aud_rst,
    input      [7:0]  aud_data,
    input             aud_valid,
    output            aud_en,
    output reg [15:0] aud_right,
    output reg [15:0] aud_left
);
    reg [2:0] vidc_sir [0:7];
    reg [8:0] vidc_sfr = 0;
    reg [7:0] aud_delay_count;
    reg [2:0] channel;
    reg signed [15:0] sum_l, sum_r;
    integer i;
    initial for (i=0;i<8;i=i+1) vidc_sir[i] = 0;

    // 0x60 names channel 7; make the three-bit wrap explicit instead of
    // letting the array index expression widen 0-1 to an out-of-range value.
    wire [2:0] sir_index = cpu_data[28:26] - 3'd1;
    always @(posedge cpu_clk) if (cpu_wr) begin
        if ({cpu_data[31:29],cpu_data[25:24]} == 5'b01100)
            vidc_sir[sir_index] <= cpu_data[2:0];
        if (cpu_data[31:28] == 4'b1100 && cpu_data[8])
            vidc_sfr <= cpu_data[8:0];
    end

    function [15:0] mu2lin;
        input [7:0] value;
        begin
            mu2lin = 16'hFF << value[7:5];
            mu2lin = {4'b0000,mu2lin[15:8],4'b0000} +
                     ({12'd0,value[4:1]} << value[7:5]);
            if (value[0]) mu2lin = 16'd0 - mu2lin;
        end
    endfunction

    wire signed [15:0] data = mu2lin(aud_data);
    reg signed [15:0] slot_l, slot_r;
    always @* begin
        slot_l = 0;
        slot_r = 0;
        case (vidc_sir[channel])
            1: slot_l = data;
            2: begin slot_l = (data >>> 1) + (data >>> 2); slot_r = data >>> 2; end
            3: begin slot_l = (data >>> 1) + (data >>> 3); slot_r = (data >>> 1) - (data >>> 3); end
            4: begin slot_l = data >>> 1; slot_r = data >>> 1; end
            5: begin slot_l = (data >>> 1) - (data >>> 3); slot_r = (data >>> 1) + (data >>> 3); end
            6: begin slot_l = data >>> 2; slot_r = (data >>> 1) + (data >>> 2); end
            7: slot_r = data;
            default: begin slot_l = 0; slot_r = 0; end
        endcase
    end

    // cedev & dev_ak in the FIFO now sees this pulse on the *same* edge as
    // the divider expires. aud_valid marks the returned byte next cycle.
    assign aud_en = !aud_rst && vidc_sfr[8] && aud_ce && (aud_delay_count == 0);
    reg sample_pending;
    always @(posedge aud_clk) begin
        if (aud_rst || !vidc_sfr[8]) begin
            channel <= 0;
            aud_delay_count <= 8'hFF;
            sample_pending <= 0;
            sum_l <= 0; sum_r <= 0;
            aud_left <= 0; aud_right <= 0;
        end else begin
            sample_pending <= aud_en;
            if (aud_ce)
                aud_delay_count <= aud_en ? vidc_sfr[7:0] : aud_delay_count - 1'd1;
            if (sample_pending) begin
                if (aud_valid) begin
                    channel <= channel + 1'd1;
                    if (channel == 7) begin
                        aud_left <= sum_l + slot_l;
                        aud_right <= sum_r + slot_r;
                        sum_l <= 0; sum_r <= 0;
                    end else begin
                        sum_l <= sum_l + slot_l;
                        sum_r <= sum_r + slot_r;
                    end
                end else begin
                    // An empty FIFO does not advance its read pointer. Do
                    // not advance stereo slot either: silence the output
                    // during the gap and resume at the same slot on refill.
                    aud_left <= 0; aud_right <= 0;
                end
            end
        end
    end
endmodule
