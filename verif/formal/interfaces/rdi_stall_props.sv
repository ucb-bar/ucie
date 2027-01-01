// pl_stallreq/lp_stallack four-phase handshake. Each side may change its
// signal only while the other's is at the matching level, and a flop separates
// the two, so the ack never answers in the cycle of the request. Every
// transition out of Active except into LinkError is preceded by a full stall. A
// PHY may change state inside the stall, or end the stall first and change
// state at any time afterwards. It may also stall and then resume in Active,
// which pl_trdy shows. This PHY does the first, and the Adapter has to handle
// all three. When the Physical Layer is the DUT its rules are asserted and the
// Adapter's are assumed, and vice versa.

module rdi_stall_props #(
  parameter bit RDI_IS_DUT = 1'b1,

  // PHY may end the stall before it changes state
  parameter bit MAY_EXIT_AFTER_STALL = 1'b0,

  // pl_stallreq arrives through its own crossing, later than the status
  parameter bit REQ_HAS_OWN_CROSSING = 1'b0,

  // Adapter uses lp_irdy to request the pl_trdy that ends a stall in
  // Active. If it cannot, the PHY has to raise pl_trdy by itself.
  parameter bit ADAPTER_REQUESTS_TRDY = 1'b1
) (
  input logic clk,
  input logic rst,
  input logic [3:0] rdi_state,
  input logic req,
  input logic ack,

  // Only for MAY_EXIT_AFTER_STALL
  input logic tx_clk = 1'b0,
  input logic irdy = 1'b0,
  input logic trdy = 1'b0
);

  default clocking cb @(posedge clk); endclocking

  // Reset may arrive at any time and changes every signal, so the rules below
  // skip the cycle after it, whose past is the reset. The init rules check that
  // cycle.
  logic rst_q;
  always_ff @(posedge clk) rst_q <= rst;
  default disable iff (rst || rst_q);

  property p_req_low_after_reset; $past(rst) |-> !req; endproperty
  property p_req_rises_with_ack_low; $rose(req) |-> !$past(ack); endproperty
  property p_req_falls_with_ack_high; $fell(req) |-> $past(ack); endproperty

  localparam logic [3:0] ACTIVE = 4'h1, PMNAK = 4'h3, LINKERROR = 4'ha;
  wire is_active = rdi_state inside {ACTIVE, PMNAK};

  // Stall that started in this Active period and has been full. If the PHY is
  // to change state after it, pl_trdy is low from the fall of pl_stallreq on.
  // If pl_trdy is high, the PHY has resumed and owes a new stall before it may
  // leave. The next stall may start before clk has seen pl_trdy, so each time
  // the PHY resumes is recorded until clk has seen it.
  logic stall_seen, stall_acked_seen, word_taken_after_stall, resume_toggle,
      resume_toggle_seen;
  wire stall_over = is_active && stall_acked_seen && !req && !ack;
  wire carried_on = word_taken_after_stall && !req ||
      resume_toggle != resume_toggle_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {stall_seen, stall_acked_seen, resume_toggle_seen} <= '0;
    end else begin
      resume_toggle_seen <= resume_toggle;
      stall_seen <= is_active && (stall_seen && !carried_on || $rose(req));
      stall_acked_seen <= is_active && (stall_acked_seen && !carried_on ||
          stall_seen && req && ack);
    end
  end
  always_ff @(posedge tx_clk or posedge rst) begin
    if (rst) begin
      {word_taken_after_stall, resume_toggle} <= '0;
    end else begin
      word_taken_after_stall <= !req && (word_taken_after_stall ||
          is_active && stall_acked_seen && trdy);
      if (!req && !word_taken_after_stall && is_active && stall_acked_seen &&
          trdy) begin
        resume_toggle <= !resume_toggle;
      end
    end
  end
  property p_active_exit_during_handshake;
    $past(is_active) && !is_active && rdi_state != LINKERROR |->
      $past(req && ack) && req && ack;
  endproperty
  property p_active_exit_after_full_stall;
    $past(is_active) && !is_active && rdi_state != LINKERROR |->
        stall_acked_seen && !carried_on;
  endproperty

  // With no stall the PHY accepts an offered word, or it changes state or
  // stalls again. After a stall that ends in Active it may wait for lp_irdy to
  // do so, if the Adapter requests with it. Otherwise it raises pl_trdy by
  // itself, and one edge of it is enough.
  wire trdy_requested = irdy ||
      !ADAPTER_REQUESTS_TRDY && stall_over && !word_taken_after_stall;
  property p_active_exit_or_transfer_eventually;
    @(posedge tx_clk) is_active && !req && !ack && trdy_requested |->
      s_eventually (trdy || !is_active || req || !trdy_requested);
  endproperty

  // State change is complete once the handshake is over, so the next one
  // waits for that, except into LinkError
  property p_state_change_after_handshake;
    !$past(is_active) && rdi_state != $past(rdi_state) &&
        rdi_state != LINKERROR |->
      $past(!req && !ack);
  endproperty

  // Stall serves a transition out of Active, so none starts in any other
  // state. The spec would allow one in LinkError, which this design does not
  // use. LinkError may still overtake a stall while it is in a crossing.
  property p_req_only_in_active;
    $rose(req) |->
        $past(is_active) || REQ_HAS_OWN_CROSSING && rdi_state == LINKERROR;
  endproperty

  property p_ack_low_after_reset; $past(rst) |-> !ack; endproperty
  property p_ack_rises_after_req; $rose(ack) |-> $past(req); endproperty
  property p_ack_falls_after_req_falls; $fell(ack) |-> !$past(req); endproperty
  // Handshake has four phases, so the Adapter releases it at some point
  property p_ack_released_eventually; !req |-> s_eventually !ack; endproperty

  if (RDI_IS_DUT) begin : g_dut
    assert_rdi_stall_req_low_after_reset: assert property (
        disable iff (1'b0) p_req_low_after_reset
    );

    assert_rdi_stall_req_rises_with_ack_low: assert property (
        p_req_rises_with_ack_low
    );

    assert_rdi_stall_req_falls_with_ack_high: assert property (
        p_req_falls_with_ack_high
    );

    assert_rdi_stall_active_exit_during_handshake: assert property (
        p_active_exit_during_handshake
    );

    assert_rdi_stall_state_change_after_handshake: assert property (
        p_state_change_after_handshake
    );

    assert_rdi_stall_req_only_in_active: assert property (p_req_only_in_active);

    // Adapter releases lp_stallack late, and the state change follows
    // immediately
    cover_rdi_stall_state_change_waited_for_ack: cover property (
        !is_active && !req && ack [*3] ##1 !ack
            ##1 !is_active && $changed(rdi_state)
    );

    assume_rdi_stall_ack_low_after_reset: assume property (
        disable iff (1'b0) p_ack_low_after_reset
    );

    assume_rdi_stall_ack_rises_after_req: assume property (
        p_ack_rises_after_req
    );

    assume_rdi_stall_ack_falls_after_req_falls: assume property (
        p_ack_falls_after_req_falls
    );

    assume_rdi_stall_ack_released_eventually: assume property (
        p_ack_released_eventually
    );
  end else begin : g_env
    assume_rdi_stall_req_low_after_reset: assume property (
        disable iff (1'b0) p_req_low_after_reset
    );

    assume_rdi_stall_req_rises_with_ack_low: assume property (
        p_req_rises_with_ack_low
    );

    assume_rdi_stall_req_falls_with_ack_high: assume property (
        p_req_falls_with_ack_high
    );
    if (MAY_EXIT_AFTER_STALL) begin : g_later
      assume_rdi_stall_active_exit_after_full_stall: assume property (
          p_active_exit_after_full_stall
      );

      assume_rdi_stall_active_exit_or_transfer_eventually: assume property (
          p_active_exit_or_transfer_eventually
      );

      assume_rdi_stall_state_change_after_handshake: assume property (
          p_state_change_after_handshake
      );

      cover_rdi_stall_active_exit_after_full_stall: cover property (
          $past(is_active) && !is_active && rdi_state != LINKERROR && !req &&
              !ack
      );

      cover_rdi_stall_active_continues_after_stall: cover property (
          is_active && carried_on
      );
    end else begin : g_inside
      assume_rdi_stall_active_exit_during_handshake: assume property (
          p_active_exit_during_handshake
      );

      assume_rdi_stall_state_change_after_handshake: assume property (
          p_state_change_after_handshake
      );

      assume_rdi_stall_req_only_in_active: assume property (
          p_req_only_in_active
      );
    end

    assert_rdi_stall_ack_low_after_reset: assert property (
        disable iff (1'b0) p_ack_low_after_reset
    );

    assert_rdi_stall_ack_rises_after_req: assert property (
        p_ack_rises_after_req
    );

    assert_rdi_stall_ack_falls_after_req_falls: assert property (
        p_ack_falls_after_req_falls
    );

    assert_rdi_stall_ack_released_eventually: assert property (
        p_ack_released_eventually
    );
  end

  cover_rdi_stall_handshake: cover property ($fell(ack));

  cover_rdi_stall_active_exit_during_handshake: cover property (
      $past(is_active) && !is_active && rdi_state != LINKERROR
  );

endmodule
