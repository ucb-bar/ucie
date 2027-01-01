// One direction of the package. Every wire has the same transport delay, and
// the test can add skew to the clock, Valid or data and jitter to each edge.
module ucie_channel (
  link_if.channel link
);
  import link_agent_pkg::*;

  localparam int VALID = LINK_VALID;
  localparam int TRACK = LINK_TRACK;
  localparam int CLK   = 18;
  localparam int SEEDS = 19;

  // $dist_normal supports only integers, so the value is drawn in millionths
  localparam int  UNIT_RMS = 1000000;

  real delay_ps       = 40.0;
  real data_rj_ps     = 0.0;
  real clk_rj_ps      = 0.0;
  real data_extra_ps  = 0.0;
  real valid_extra_ps = 0.0;
  real clk_extra_ps   = 0.0;

  // Values on the package, driven by the die or by the testbench in its place
  wire [LINK_DATA_LANES-1:0] data;
  wire                       valid;
  wire                       clk_p;
  wire                       clk_n;
  wire                       source_p;
  wire                       source_n;

  logic sb_flip;
  logic relays;
  logic relay_clk;
  logic relay_data;

  int seed [SEEDS];
  initial foreach (seed[i]) seed[i] = $urandom;

  function automatic real wire_delay(int lane, real rj_ps, real extra_ps);
    real delay_total_ps = delay_ps + extra_ps;
    if (rj_ps > 0.0)
      delay_total_ps += rj_ps * $dist_normal(seed[lane], 0, UNIT_RMS) / UNIT_RMS;
    return delay_total_ps < 0.0 ? 0.0 : delay_total_ps;
  endfunction

  for (genvar i = 0; i < LINK_DATA_LANES; i++) begin : g_data
    // Upper Lanes of a narrow link are unconnected, so their order doesn't
    // matter
    localparam int FAR = i < LINK_DATA_LANES / 2 ? LINK_DATA_LANES / 2 - 1 - i
                                                 : i;
    wire sent = link.broken[i]   ? 1'b0 :
                !link.crossed    ? data[i] ^ link.noise[i] :
                link.crossed_x8  ? data[FAR] :
                                   data[LINK_DATA_LANES-1-i];
    always @(sent)
      link.rx_data[i] <= #(wire_delay(i, data_rj_ps, data_extra_ps)) sent;
  end
  always @(valid, link.loose_valid, link.noise_valid)
    link.rx_valid <=
      #(wire_delay(VALID, data_rj_ps, valid_extra_ps))
        link.loose_valid ? 1'bz  : link.cut_valid ? 1'b0 :
        link.noise_valid ? ~valid : valid;
  always @(valid) link.sent_valid <= #(delay_ps + valid_extra_ps) valid;
  always @(link.tx_track) if (!link.skip_track)
    link.rx_track <= #(wire_delay(TRACK, data_rj_ps, 0.0)) link.tx_track;

  // Only the P wire has jitter, so it also appears between P and N
  always @(clk_p) if (!link.skip_clk && !link.stop_clk)
    link.rx_clk_p <=
      #(wire_delay(CLK, clk_rj_ps, clk_extra_ps)) clk_p ^ link.flip_clk;
  always @(clk_n) if (!link.stop_clk)
    link.rx_clk_n <= #(delay_ps + clk_extra_ps) clk_n ^ link.flip_clk;
  always @(link.tx_sb_clk, link.sb_dead, relays, relay_clk)
    link.rx_sb_clk <= #(delay_ps + 1000.0 * link.sb_late_ns)
      link.sb_dead ? 1'b0 : relays ? relay_clk : link.tx_sb_clk;
  always @(link.tx_sb_data, link.sb_dead, sb_flip, relays, relay_data)
    link.rx_sb_data <= #(delay_ps + 1000.0 * link.sb_late_ns)
      link.sb_dead ? 1'b0 :
      relays       ? relay_data : link.tx_sb_data ^ sb_flip;

  pattern_source u_source (
    .link  (link),
    .data  (data),
    .valid (valid),
    .clk_p (source_p),
    .clk_n (source_n)
  );

  extra_cycle u_extra (
    .link  (link),
    .clk_p (source_p),
    .clk_n (source_n),
    .out_p (clk_p),
    .out_n (clk_n)
  );

  sb_editor u_editor (
    .link (link),
    .flip (sb_flip)
  );

  sb_relay u_relay (
    .link    (link),
    .relays  (relays),
    .sb_clk  (relay_clk),
    .sb_data (relay_data)
  );
endmodule
