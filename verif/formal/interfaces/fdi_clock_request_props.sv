// pl_clk_req/lp_clk_ack handshake on FDI and what the Adapter has to do
// during it. When the Protocol Layer is the DUT its rules are asserted and the
// Adapter's are assumed, and vice versa.

module fdi_clock_request_props
  import spec_fdi_pkg::*;
#(
  parameter bit PROTOCOL_IS_DUT = 1'b1,

  // Adapter without clock gating may tie pl_clk_req to 1
  parameter bit REQ_MAY_BE_TIED = 1'b0,

  // Maximum cycles from the request to the acknowledge. FDI specifies no
  // number, so this is what this Protocol Layer needs. Another implementation
  // may need more.
  parameter int MAX_ACK_CYCLES = 2
) (
  input logic clk,
  input logic rst,
  input logic pl_clk_req,
  input logic lp_clk_ack,
  input logic [3:0] pl_state_sts,
  input logic pl_inband_pres,
  input logic pl_phyinrecenter,
  input logic pl_rx_active_req,
  input logic pl_cerror,
  input logic pl_nferror,
  input logic pl_cfg_vld,
  input logic pl_cfg_crd
);

  default clocking cb @(posedge clk); endclocking

  // Reset may arrive at any time and changes every signal, so the rules skip
  // the cycle after it
  logic rst_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) rst_q <= 1'b1;
    else rst_q <= 1'b0;
  end
  default disable iff (rst || rst_q);

  req_ack_handshake_props #(
    .REQUESTER_IS_DUT(!PROTOCOL_IS_DUT), .ACK_DELAY_CYCLES(1),
    .REQ_MAY_BE_TIED(REQ_MAY_BE_TIED)
  ) u_handshake (.clk, .rst, .req(pl_clk_req), .ack(lp_clk_ack));

  wire clocks_running = pl_clk_req && lp_clk_ack;
  wire was_gating_allowed = may_gate($past(pl_state_sts));

  // Request is up before a state that allows gating ends
  property p_asserted_before_state_exit;
    was_gating_allowed && pl_state_sts != $past(pl_state_sts) &&
      pl_state_sts != STS_LINKERROR |-> $past(pl_clk_req);
  endproperty

  // Logic on the Adapter side that waits for the clocks needs the wait to end
  property p_ack_within_limit;
    (pl_clk_req && !lp_clk_ack)[*MAX_ACK_CYCLES] |=> lp_clk_ack;
  endproperty

  // Entry into LinkError may happen first and the handshake afterwards. The
  // state then stays until the handshake is complete.
  logic linkerror_not_acked;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      linkerror_not_acked <= 1'b0;
    end else begin
      linkerror_not_acked <= !clocks_running && (linkerror_not_acked ||
        was_gating_allowed && pl_state_sts == STS_LINKERROR &&
            !$past(pl_clk_req));
    end
  end
  property p_linkerror_held_until_handshake;
    linkerror_not_acked |-> pl_state_sts == STS_LINKERROR;
  endproperty
  property p_asserted_after_linkerror_entry;
    linkerror_not_acked |-> s_eventually pl_clk_req;
  endproperty

  property p_error_reports_only_with_clocks_on;
    may_gate(pl_state_sts) && (pl_cerror || pl_nferror) |-> clocks_running;
  endproperty

  // This Protocol Layer keeps the clocks on for the sideband in every state.
  // Another implementation may do so only where gating is allowed.
  property p_sideband_only_with_clocks_on; pl_cfg_vld || pl_cfg_crd |->
      clocks_running; endproperty
  property p_sideband_only_with_clocks_on_if_gated;
    may_gate(pl_state_sts) && (pl_cfg_vld || pl_cfg_crd) |-> clocks_running;
  endproperty

  if (PROTOCOL_IS_DUT) begin : g_protocol
    assert_fdi_clock_req_ack_within_limit: assert property (p_ack_within_limit);

    assume_fdi_clock_req_asserted_before_state_exit: assume property (
        p_asserted_before_state_exit
    );

    assume_fdi_clock_req_linkerror_held_until_handshake: assume property (
        p_linkerror_held_until_handshake
    );

    assume_fdi_clock_req_asserted_after_linkerror_entry: assume property (
        p_asserted_after_linkerror_entry
    );

    assume_fdi_clock_req_error_reports_only_with_clocks_on: assume property (
        p_error_reports_only_with_clocks_on
    );

    assume_fdi_clock_req_sideband_only_with_clocks_on_if_gated: assume property
        (
            p_sideband_only_with_clocks_on_if_gated
        );
  end else begin : g_adapter
    assume_fdi_clock_req_ack_within_limit: assume property (p_ack_within_limit);

    // This Adapter raises the request before any state that allows gating ends,
    // including while entering LinkError. The spec lets the handshake follow
    // there, in which case LinkError has to wait for it, but that case never
    // occurs.
    assert_fdi_clock_req_asserted_before_state_exit: assert property (
        was_gating_allowed && pl_state_sts != $past(pl_state_sts) |->
            $past(pl_clk_req)
    );

    assert_fdi_clock_req_error_reports_only_with_clocks_on: assert property (
        p_error_reports_only_with_clocks_on
    );

    assert_fdi_clock_req_sideband_only_with_clocks_on: assert property (
        p_sideband_only_with_clocks_on
    );

    // Change of a level is acknowledged only when a handshake ends after it,
    // so the level doesn't change again before that. The target of the Protocol
    // Layer doesn't rely on this, as it never gates its clocks.
    localparam int LEVEL_COUNT = 3;
    wire [LEVEL_COUNT-1:0] reported_levels = {pl_inband_pres, pl_phyinrecenter,
                               pl_rx_active_req};
    logic [LEVEL_COUNT-1:0] reported_levels_q, unacked_changes_q;
    wire [LEVEL_COUNT-1:0] changed = reported_levels ^ reported_levels_q;
    always_ff @(posedge clk or posedge rst) begin
      if (rst) begin
        {reported_levels_q, unacked_changes_q} <= '0;
      end else begin
        reported_levels_q <= reported_levels;
        unacked_changes_q <= clocks_running ? '0 : unacked_changes_q | changed;
      end
    end
    for (genvar i = 0; i < LEVEL_COUNT; i++) begin : g_level
      assert_fdi_clock_req_level_change_gets_handshake: assert property (
          changed[i] |-> s_eventually clocks_running
      );

      assert_fdi_clock_req_level_stable_until_handshake: assert property (
          changed[i] |-> !unacked_changes_q[i]
      );
    end
  end

  // Level may lead the request or follow it
  cover_fdi_clock_req_level_change_before_req: cover property (
      $rose(pl_inband_pres) && !pl_clk_req ##[1:$] clocks_running
  );

  cover_fdi_clock_req_req_before_level_change: cover property (
      pl_clk_req && !lp_clk_ack && !pl_inband_pres ##1 $rose(pl_inband_pres)
  );

  cover_fdi_clock_req_linkerror_before_req: cover property (
      linkerror_not_acked ##1 clocks_running
  );

  cover_fdi_clock_req_second_handshake: cover property (
      $fell(lp_clk_ack) ##[1:$] $rose(lp_clk_ack)
  );

endmodule
