// Rules of one direction of a sideband config port, on RDI and FDI. The sender
// drives `cfg` and `cfg_vld`, and the receiver returns credits on `cfg_crd`.
// Each does so only while its clock or wake handshake is up.

module config_port_props
  import sideband_packet_pkg::*;
#(
  parameter bit SENDER_IS_DUT = 1'b1,
  parameter int CREDITS = 32,
  localparam int CREDIT_WIDTH = $clog2(CREDITS + 1)
) (
  input logic clk,
  input logic rst,
  input logic cfg_vld,
  input logic packet_start,
  input logic packet_open,
  input logic [4:0] start_opcode,
  input logic cfg_crd,

  // Clock or wake handshakes of the sender and the receiver
  input logic sender_clocks,
  input logic receiver_clocks,

  // Parent allows the receiver to hold its credits past this cycle
  input logic credit_excused = 1'b0,

  // Same for the first credit returned after the sender has run out
  input logic last_credit_excused = 1'b0,

  // No credit is left for a request or message
  output logic no_credit,

  // Credits the receiver still has to give back
  output logic [CREDIT_WIDTH-1:0] credits_out
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Credits available to the sender. A completion uses none.
  logic [CREDIT_WIDTH-1:0] credits;
  assign no_credit = credits == '0;
  assign credits_out = CREDIT_WIDTH'(CREDITS) - credits;
  wire spend = packet_start && !is_completion(start_opcode);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) credits <= CREDIT_WIDTH'(CREDITS);
    else credits <= credits - CREDIT_WIDTH'(spend) + CREDIT_WIDTH'(cfg_crd);
  end

  property p_no_gap;
    packet_open |-> cfg_vld;
  endproperty
  property p_credit;
    spend |-> credits != '0;
  endproperty
  property p_sender_clocks;
    cfg_vld |-> sender_clocks;
  endproperty

  // Only a spent credit is returned
  property p_no_excess;
    cfg_crd |-> credits != CREDIT_WIDTH'(CREDITS);
  endproperty
  property p_receiver_clocks;
    cfg_crd |-> receiver_clocks;
  endproperty

  // Every credit is returned, otherwise the sender stops permanently
  property p_credit_returns;
    credits != CREDIT_WIDTH'(CREDITS) |->
      s_eventually (cfg_crd || credit_excused);
  endproperty

  // With no credit left, one is returned whatever else is sent, as requests can
  // hold only a few of them and messages have priority over everything
  property p_last_credit_returns;
    credits == '0 |-> s_eventually (cfg_crd || last_credit_excused);
  endproperty

  if (SENDER_IS_DUT) begin : g_dut
    assert_config_port_no_gap: assert property (p_no_gap);

    assert_config_port_credit_used_and_returned: assert property (p_credit);

    assert_config_port_sender_clocks: assert property (p_sender_clocks);

    assume_config_port_no_excess: assume property (p_no_excess);

    assume_config_port_receiver_clocks: assume property (p_receiver_clocks);

    assume_config_port_credit_returns: assume property (p_credit_returns);

    assume_config_port_last_credit_returns: assume property (
        p_last_credit_returns
    );
  end else begin : g_env
    assume_config_port_no_gap: assume property (p_no_gap);

    assume_config_port_credit_used_and_returned: assume property (p_credit);

    assume_config_port_sender_clocks: assume property (p_sender_clocks);

    assert_config_port_no_excess: assert property (p_no_excess);

    assert_config_port_receiver_clocks: assert property (p_receiver_clocks);

    assert_config_port_credit_returns: assert property (p_credit_returns);

    assert_config_port_last_credit_returns: assert property (
        p_last_credit_returns
    );
  end

  cover_config_port_no_credit: cover property (no_credit);

endmodule
