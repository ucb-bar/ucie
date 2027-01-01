// Assumptions of the 256B flit CRC, proven where a flit path drives it

module flit_crc_beats_props
  import verif_cfg_pkg::*;
  import spec_flit_crc_pkg::*;
#(
  localparam int FLIT_BYTES = 256,
  localparam int BEATS = FLIT_BYTES / N_BYTES,
  localparam int BEAT_W = BEATS > 2 ? $clog2(BEATS) : 1
) (
  input logic clk,
  input logic rst,
  input logic accept,
  input logic [BEAT_W-1:0] beat,
  input logic latency_optimized
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  logic [BEAT_W-1:0] due;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) due <= '0;
    else if (accept) due <= int'(beat) == BEATS - 1 ? '0 : beat + 1'b1;
    else due <= beat;
  end

  assert_flit_256b_crc_beat_in_order: assert property (beat == due || beat == '0);
  if (BEATS > 1) begin : g_many_beats
    assert_flit_256b_crc_format_stable_through_flit: assert property (
        ##1 beat != 0 |-> $stable(latency_optimized)
    );
  end

endmodule

bind Flit256BCrc flit_crc_beats_props u_beats (
  .clk(clock), .rst(reset), .accept(io_accept), .beat(io_beat),
  .latency_optimized(io_latencyOptimized));
