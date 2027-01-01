// Receive gate that RDI closes before it leaves Active, so no pl_valid or
// pl_error appears outside Active. rdi_controller asserts the hold and assumes
// the answer, and logical_phy the opposite. The same applies to the signal that
// directs the chip to accept no more words.

module rdi_rx_gate_props #(
  parameter bit RDI_IS_DUT = 1'b1
) (
  input logic clk,
  input logic rst,
  input logic [3:0] rdi_state,
  input logic rx_hold,
  input logic rx_shut,

  // LinkError is pending. RDI has all causes, the logical PHY only its own.
  input logic link_error_due,
  input logic training_timeout,
  input logic rx_drop
);

  default clocking cb @(posedge clk); endclocking

  // Reset may arrive at any time and changes every signal, so the rules skip
  // the cycle after it, whose past is the reset
  logic rst_q;
  always_ff @(posedge clk) rst_q <= rst;
  default disable iff (rst || rst_q);

  localparam logic [3:0] STS_ACTIVE = 4'b0001, STS_PMNAK = 4'b0011,
    STS_LINKERROR = 4'b1010;
  wire is_active = rdi_state inside {STS_ACTIVE, STS_PMNAK};

  // Low out of reset
  property p_hold_low_after_reset;
    $past(rst) |-> !rx_hold;
  endproperty

  // Status leaves Active only once the receive side is closed
  property p_closed_before_active_exit;
    $past(is_active) && !is_active |-> $past(rx_hold && rx_shut);
  endproperty

  // It stays closed until RDI has left Active, and opens before the next Active
  property p_hold_until_active_exit;
    $past(is_active && rx_hold) && is_active |-> rx_hold;
  endproperty
  property p_open_at_active_entry;
    is_active && !$past(is_active) |-> !rx_hold;
  endproperty

  // Answer is held for as long as it is requested, and always arrives
  property p_closed_while_held;
    $past(rx_hold && rx_shut) && rx_hold |-> rx_shut;
  endproperty
  property p_closed_eventually;
    rx_hold |-> s_eventually (rx_shut || !rx_hold);
  endproperty

  // Only LinkError closes the receive side while words are still in flight. The
  // chip is signaled one clock after the cause, as early as the gate can close,
  // and the drop lasts until the next Active, when its queue has started over.
  property p_drop_on_link_error;
    $past(link_error_due) || rdi_state == STS_LINKERROR |-> rx_drop;
  endproperty
  property p_drop_ends_after_active;
    $fell(rx_drop) |-> $past(rdi_state) == STS_ACTIVE;
  endproperty

  // Once a Link in Active drops words, it keeps dropping them, as the Link is
  // ending
  logic was_active;
  always_ff @(posedge clk) was_active <= !rst && is_active;
  property p_drop_held_while_active;
    $past(is_active && was_active && rx_drop) && is_active |-> rx_drop;
  endproperty

  // Otherwise no word is dropped
  property p_drop_only_on_link_error;
    $rose(rx_drop) |->
        $past(link_error_due) || rdi_state == STS_LINKERROR;
  endproperty

  // In Active a drop lasts only with the hold, or after a timeout, which also
  // ends the Link
  logic timeout_seen;
  always_ff @(posedge clk) begin
    timeout_seen <= !rst && is_active && (timeout_seen || training_timeout);
  end
  property p_drop_in_active_has_cause;
    is_active && $past(is_active) && rx_drop |-> rx_hold || timeout_seen;
  endproperty

  if (RDI_IS_DUT) begin : g_dut
    assert_rdi_rx_gate_drop_on_link_error: assert property (
        p_drop_on_link_error
    );

    assert_rdi_rx_gate_drop_ends_after_active: assert property (
        p_drop_ends_after_active
    );

    assert_rdi_rx_gate_drop_held_while_active: assert property (
        p_drop_held_while_active
    );

    assert_rdi_rx_gate_drop_only_on_link_error: assert property (
        p_drop_only_on_link_error
    );

    assert_rdi_rx_gate_drop_in_active_has_cause: assert property (
        p_drop_in_active_has_cause
    );

    assert_rdi_rx_gate_hold_low_after_reset: assert property (
        disable iff (1'b0) p_hold_low_after_reset
    );

    assert_rdi_rx_gate_closed_before_active_exit: assert property (
        p_closed_before_active_exit
    );

    assert_rdi_rx_gate_hold_until_active_exit: assert property (
        p_hold_until_active_exit
    );

    assert_rdi_rx_gate_open_at_active_entry: assert property (
        p_open_at_active_entry
    );

    assume_rdi_rx_gate_closed_while_held: assume property (p_closed_while_held);

    assume_rdi_rx_gate_closed_eventually: assume property (p_closed_eventually);
  end else begin : g_env
    assume_rdi_rx_gate_drop_on_link_error: assume property (
        p_drop_on_link_error
    );

    assume_rdi_rx_gate_drop_ends_after_active: assume property (
        p_drop_ends_after_active
    );

    assume_rdi_rx_gate_drop_held_while_active: assume property (
        p_drop_held_while_active
    );

    assume_rdi_rx_gate_drop_in_active_has_cause: assume property (
        p_drop_in_active_has_cause
    );

    assume_rdi_rx_gate_hold_low_after_reset: assume property (
        disable iff (1'b0) p_hold_low_after_reset
    );

    assume_rdi_rx_gate_closed_before_active_exit: assume property (
        p_closed_before_active_exit
    );

    assume_rdi_rx_gate_hold_until_active_exit: assume property (
        p_hold_until_active_exit
    );

    assume_rdi_rx_gate_open_at_active_entry: assume property (
        p_open_at_active_entry
    );
  end

  // RDI leaves Active after the gate has taken some time to close
  cover_rdi_rx_gate_gate_closes_after_delay: cover property (
      is_active && rx_hold && !rx_shut ##1 is_active && rx_hold && !rx_shut
          ##[1:$] !is_active
  );

endmodule
