// Assumptions on clk that a rule on tx_clk or rx_clk depends on, checked in
// every step instead of only at the next edge of clk. An input of clk changes
// after an edge of clk, and the next edge is the first to check it. A rule that
// fails before that edge would end its trace on an input that isn't allowed.
//
// "Before" is always the value that clk sampled last. The present value of an
// Adapter output is never used, because that would also exclude a trace in
// which the Adapter changes it in the same step. This adds nothing to the
// assumptions, as prove.tcl shows. Each trace that ends here would break the
// one on clk.

module promises_between_edges_props
  import spec_fdi_pkg::*;
(
  input logic clk,
  input logic tx_clk,
  input logic rx_clk,
  input logic rst,

  // Inputs of the Adapter
  input logic [3:0] rdi_sts,
  input logic inband_pres,
  input logic phyinrecenter,
  input logic clk_req,
  input logic fdi_stallack,
  input logic fdi_rx_active_sts,

  // Outputs of the Adapter and the stall request, which has a separate clock
  input logic rdi_stallreq,
  input logic rdi_stallack,
  input logic lp_linkerror,
  input logic fdi_stallreq,
  input logic fdi_rx_active_req,

  // State that the checkers hold on clk for these assumptions
  input logic power_state_req_seen,
  input logic asked,
  input logic passing,
  input logic down_wanted,
  input logic inband_pres_is_new,
  input logic was_low_long_enough,
  input logic was_linkerror_long_enough,
  input logic was_in_linkerror,
  input logic clocks_saw_linkerror,
  input logic stall_acked_seen,
  input logic carried_on,
  input logic was_in_reset,
  input logic was_reset_long_enough,
  input logic credits_are_back
);

  logic rst_q, inband_pres_q, phyinrecenter_q, clk_req_q, fdi_stallack_q,
      fdi_rx_active_sts_q, rdi_stallreq_q, rdi_stallack_q, lp_linkerror_q,
      fdi_stallreq_q, fdi_rx_active_req_q;
  logic [3:0] rdi_sts_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      rst_q <= 1'b1;
      rdi_sts_q <= STS_RESET;
      {inband_pres_q, phyinrecenter_q, clk_req_q, fdi_stallack_q,
          fdi_rx_active_sts_q, rdi_stallreq_q, rdi_stallack_q, lp_linkerror_q,
          fdi_stallreq_q, fdi_rx_active_req_q} <= '0;
    end else begin
      rst_q <= 1'b0;
      rdi_sts_q <= rdi_sts;
      {inband_pres_q, phyinrecenter_q, clk_req_q, fdi_stallack_q,
          fdi_rx_active_sts_q, rdi_stallreq_q, rdi_stallack_q, lp_linkerror_q,
          fdi_stallreq_q, fdi_rx_active_req_q} <=
        {inband_pres, phyinrecenter, clk_req, fdi_stallack,
          fdi_rx_active_sts, rdi_stallreq, rdi_stallack, lp_linkerror,
          fdi_stallreq, fdi_rx_active_req};
    end
  end

  wire active = is_active(rdi_sts);
  wire was_active = is_active(rdi_sts_q);
  wire link_up = active || rdi_sts == STS_RETRAIN;
  wire was_link_up = was_active || rdi_sts_q == STS_RETRAIN;
  wire moves = rdi_sts != rdi_sts_q;
  wire enters_active = moves && rdi_sts == STS_ACTIVE;
  wire starts_link = enters_active && rdi_sts_q == STS_RESET;
  wire leaves_linkerror = moves && rdi_sts_q == STS_LINKERROR;
  wire leaves_down_state = moves && drops_data(rdi_sts_q) &&
    !drops_data(rdi_sts);
  wire pres_rises = inband_pres && !inband_pres_q;

  // Each promise has a condition under which it applies, and what it then
  // requires
  typedef enum int {
    PowerStateNever, PassAskedFor, PassEndsDown, PresBeforeActive, PresIsNew,
    PresLowLongEnough, PresGoneAfterDown, RecenterGoneAfterDown,
    PresAfterTraining, ClockReqBeforeExit, LinkerrorHeld, LinkerrorLasts,
    LinkerrorOutlastsClocks, ExitAfterStall, MoveAfterStall, ResetLasts,
    CreditsBackInReset, FdiAckAfterReq, FdiAckHeldWithReq, FdiReceiveAfterReq,
    PromiseCount
  } promise_e;
  logic [PromiseCount-1:0] applies, kept;
  always_comb begin
    applies = '0;
    kept = '0;

    // rdi_phy_props
    applies[PowerStateNever] = moves;
    kept[PowerStateNever] = !(rdi_sts inside {STS_L1, STS_L2}) &&
      (rdi_sts != STS_PMNAK || power_state_req_seen);
    applies[PassAskedFor] = enters_active && rdi_sts_q == STS_RETRAIN && !asked;
    kept[PassAskedFor] = down_wanted;
    applies[PassEndsDown] = passing && rdi_sts != STS_ACTIVE;
    kept[PassEndsDown] = drops_data(rdi_sts) || rdi_sts == STS_RETRAIN;
    applies[PresBeforeActive] = starts_link;
    kept[PresBeforeActive] = inband_pres_q;
    applies[PresIsNew] = starts_link;
    kept[PresIsNew] = inband_pres_is_new;
    applies[PresLowLongEnough] = pres_rises && rdi_sts != STS_LINKERROR;
    kept[PresLowLongEnough] = was_low_long_enough;
    applies[PresGoneAfterDown] = leaves_down_state;
    kept[PresGoneAfterDown] = !inband_pres;
    applies[RecenterGoneAfterDown] = leaves_down_state;
    kept[RecenterGoneAfterDown] = !phyinrecenter;
    applies[PresAfterTraining] = pres_rises;
    kept[PresAfterTraining] = !link_up && !was_link_up && phyinrecenter_q;
    applies[ClockReqBeforeExit] = moves && rdi_sts_q == STS_RESET &&
      rdi_sts != STS_LINKERROR;
    kept[ClockReqBeforeExit] = clk_req_q;
    applies[LinkerrorHeld] = rdi_sts_q == STS_LINKERROR && lp_linkerror_q;
    kept[LinkerrorHeld] = rdi_sts == STS_LINKERROR;
    applies[LinkerrorLasts] = leaves_linkerror;
    kept[LinkerrorLasts] = was_linkerror_long_enough;

    // d2d_adapter_clocks_props
    applies[LinkerrorOutlastsClocks] = was_in_linkerror &&
      rdi_sts != STS_LINKERROR;
    kept[LinkerrorOutlastsClocks] = clocks_saw_linkerror;

    // rdi_stall_props
    applies[ExitAfterStall] = was_active && !active && rdi_sts != STS_LINKERROR;
    kept[ExitAfterStall] = stall_acked_seen && !carried_on;
    applies[MoveAfterStall] = !was_active && moves && rdi_sts != STS_LINKERROR;
    kept[MoveAfterStall] = !rdi_stallreq_q && !rdi_stallack_q;

    // d2d_adapter_fv
    applies[ResetLasts] = active && was_in_reset;
    kept[ResetLasts] = was_reset_long_enough;
    applies[CreditsBackInReset] = active && was_in_reset;
    kept[CreditsBackInReset] = credits_are_back;

    // fdi_stall_props and fdi_receive_props
    applies[FdiAckAfterReq] = fdi_stallack && !fdi_stallack_q;
    kept[FdiAckAfterReq] = fdi_stallreq_q;
    applies[FdiAckHeldWithReq] = !fdi_stallack && fdi_stallack_q;
    kept[FdiAckHeldWithReq] = !fdi_stallreq_q;
    applies[FdiReceiveAfterReq] = fdi_rx_active_sts && !fdi_rx_active_sts_q;
    kept[FdiReceiveAfterReq] = fdi_rx_active_req_q;
  end

  // After a reset there is no earlier value yet
  wire judged = !rst && !rst_q;
  wire [PromiseCount-1:0] broken = judged ? applies & ~kept : '0;
  for (genvar i = 0; i < PromiseCount; i++) begin : g_promise
    always_comb begin
      assume_promise_between_edges: assume (!broken[i]);
    end

    cover_promise_between_edges_kept: cover property (
        @(posedge tx_clk or posedge rx_clk) judged && applies[i] && kept[i]
    );
  end

endmodule
