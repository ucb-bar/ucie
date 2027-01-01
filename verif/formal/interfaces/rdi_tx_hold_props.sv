// Rules while RDI is leaving Active for LinkError, which can take some cycles
// as both gates close first. The mainband sends nothing more from then on.
// rdi_controller asserts this and logical_phy assumes it.

module rdi_tx_hold_props #(
  parameter bit RDI_IS_DUT = 1'b1
) (
  input logic clk,
  input logic rst,
  input logic [3:0] rdi_state,

  // Fatal errors of the Physical Layer, and lp_linkerror of the Adapter
  input logic fatal,
  input logic tx_hold,

  // Signals the chip to accept no more words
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

  // High in the cycle after the error, however short the error, until RDI has
  // left Active
  property p_asserted_after_fatal_error;
    $past(is_active && fatal) && is_active |-> tx_hold;
  endproperty
  property p_held_until_active_exit;
    $past(is_active && tx_hold) && is_active |-> tx_hold;
  endproperty

  // Low when the next Active starts
  property p_low_at_active_entry;
    is_active && !$past(is_active) |-> !tx_hold;
  endproperty

  // It rises only with a transition to LinkError, so it never keeps an Active
  // state closed
  property p_followed_by_linkerror;
    $past(is_active && tx_hold) && !is_active |-> rdi_state == STS_LINKERROR;
  endproperty

  // It also closes the receive side, so the chip has been signaled by then
  property p_receive_dropped;
    is_active && tx_hold |-> rx_drop;
  endproperty
  property p_active_ends_eventually;
    tx_hold |-> s_eventually !is_active;
  endproperty

  if (RDI_IS_DUT) begin : g_dut
    assert_rdi_tx_hold_asserted_after_fatal_error: assert property (
        p_asserted_after_fatal_error
    );

    assert_rdi_tx_hold_held_until_active_exit: assert property (
        p_held_until_active_exit
    );

    assert_rdi_tx_hold_low_at_active_entry: assert property (
        p_low_at_active_entry
    );

    assert_rdi_tx_hold_followed_by_linkerror: assert property (
        p_followed_by_linkerror
    );

    assert_rdi_tx_hold_receive_dropped: assert property (p_receive_dropped);

    assert_rdi_tx_hold_active_ends_eventually: assert property (
        p_active_ends_eventually
    );
  end else begin : g_env
    assume_rdi_tx_hold_asserted_after_fatal_error: assume property (
        p_asserted_after_fatal_error
    );

    assume_rdi_tx_hold_held_until_active_exit: assume property (
        p_held_until_active_exit
    );

    assume_rdi_tx_hold_low_at_active_entry: assume property (
        p_low_at_active_entry
    );

    assume_rdi_tx_hold_receive_dropped: assume property (p_receive_dropped);
  end

  // Error ends before RDI has left Active
  cover_rdi_tx_hold_active_exit_after_error_ends: cover property (
      is_active && fatal ##1 is_active && !fatal && tx_hold ##[1:$] !is_active
  );

endmodule
