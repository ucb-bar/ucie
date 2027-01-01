// lp_wake_req/pl_wake_ack handshake on FDI and what the Protocol Layer has
// to do during it. When the Protocol Layer is the DUT its rules are asserted
// and the Adapter's are assumed, and vice versa.

module fdi_wake_request_props
  import spec_fdi_pkg::*;
#(
  parameter bit PROTOCOL_IS_DUT = 1'b1,

  // Protocol Layer without clock gating may tie lp_wake_req to 1
  parameter bit REQ_MAY_BE_TIED = 1'b0,

  // With 0 the Protocol Layer cannot start a request on lp_cfg
  parameter bit SENDS_REQUESTS = 1'b1
) (
  input logic clk,
  input logic rst,
  input logic lp_wake_req,
  input logic pl_wake_ack,
  input logic [3:0] pl_state_sts,
  input logic [3:0] lp_state_req,
  input logic lp_linkerror,
  input logic lp_cfg_vld,
  input logic lp_cfg_crd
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
    .REQUESTER_IS_DUT(PROTOCOL_IS_DUT), .ACK_DELAY_CYCLES(1),
    .REQ_MAY_BE_TIED(REQ_MAY_BE_TIED)
  ) u_handshake (.clk, .rst, .req(lp_wake_req), .ack(pl_wake_ack));

  wire clocks_awake = lp_wake_req && pl_wake_ack;

  // State request that leaves a state in which the clocks may be off
  function automatic logic asks_to_leave(
      logic [3:0] rdi_state, logic [3:0] req);
    case (rdi_state)
      STS_RESET: return req inside {REQ_ACTIVE, REQ_LINKRESET, REQ_DISABLED};
      STS_LINKRESET: return req inside {REQ_ACTIVE, REQ_DISABLED};
      STS_DISABLED: return req == REQ_ACTIVE;
      default: return 1'b0;
    endcase
  endfunction

  // State request may be raised before the clocks are on, and may even be
  // withdrawn again
  property p_asserted_for_state_req;
    asks_to_leave(pl_state_sts, lp_state_req) |->
      s_eventually (clocks_awake || !may_gate(pl_state_sts));
  endproperty
  property p_asserted_for_linkerror;
    lp_linkerror && may_gate(pl_state_sts) |->
      s_eventually (clocks_awake || !may_gate(pl_state_sts));
  endproperty

  // This Protocol Layer keeps the clocks on for the sideband in every state.
  // Another implementation may do so only where gating is allowed.
  property p_sideband_only_while_awake; lp_cfg_vld || lp_cfg_crd |->
      clocks_awake; endproperty
  property p_sideband_only_while_awake_if_gated;
    may_gate(pl_state_sts) && (lp_cfg_vld || lp_cfg_crd) |-> clocks_awake;
  endproperty

  if (PROTOCOL_IS_DUT) begin : g_protocol
    assert_fdi_wake_req_asserted_for_state_req: assert property (
        p_asserted_for_state_req
    );

    assert_fdi_wake_req_asserted_for_linkerror: assert property (
        p_asserted_for_linkerror
    );
    if (SENDS_REQUESTS) begin : g_requests
      assert_fdi_wake_req_sideband_only_while_awake: assert property (
          p_sideband_only_while_awake
      );
    end
  end else begin : g_adapter
    assume_fdi_wake_req_asserted_for_state_req: assume property (
        p_asserted_for_state_req
    );

    assume_fdi_wake_req_asserted_for_linkerror: assume property (
        p_asserted_for_linkerror
    );

    assume_fdi_wake_req_sideband_only_while_awake_if_gated: assume property (
        p_sideband_only_while_awake_if_gated
    );
  end

  // State request comes first, as allowed, and the clocks turn on after it
  cover_fdi_wake_req_state_req_before_wake_ack: cover property (
      asks_to_leave(pl_state_sts, lp_state_req) && !pl_wake_ack ##[1:$]
        asks_to_leave(pl_state_sts, lp_state_req) && clocks_awake
  );

  cover_fdi_wake_req_asserted_for_linkerror: cover property (
      lp_linkerror && may_gate(pl_state_sts) ##[0:$] clocks_awake
  );
  if (!(PROTOCOL_IS_DUT && REQ_MAY_BE_TIED)) begin : g_drops
    cover_fdi_wake_req_second_handshake: cover property (
        $fell(pl_wake_ack) ##[1:$] $rose(pl_wake_ack)
    );
  end

endmodule
