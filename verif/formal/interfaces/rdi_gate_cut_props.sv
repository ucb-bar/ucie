// Rules for closing the pl_trdy gate during Active. After an acknowledged stall
// the Adapter offers nothing until the copy in the TX domain has closed too.
// LinkError needs no stall, so nothing informs the Adapter and it may start a
// word at any time. That word is never accepted, as the gate then stays closed
// until RDI leaves Active. rdi_controller asserts this and mainband_tx_domain
// assumes it.

module rdi_gate_cut_props #(
  parameter bit RDI_IS_DUT = 1'b1,

  // Copy closes some cycles after the gate, not in the same cycle
  parameter bit GATE_COPY_IS_DELAYED = 1'b1
) (
  input logic clk,
  input logic rst,

  // RDI is in Active or Active.PMNAK
  input logic active,

  // lp_irdy and lp_valid
  input logic offer,
  input logic trdy_enable,
  input logic trdy_open,
  output logic cut
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Offer that is up as the gate closes, or on a closed gate whose copy is
  // still open, shows that no stall closed it, as lp_stallack keeps lp_irdy and
  // lp_valid low. On a single clock the copy closes with the gate.
  logic offer_cut_q, trdy_enable_q;
  assign cut = active &&
    (offer_cut_q || offer && !trdy_enable && (trdy_open || trdy_enable_q));
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      offer_cut_q <= 1'b0;
      trdy_enable_q <= 1'b0;
    end else begin
      offer_cut_q <= cut;
      trdy_enable_q <= trdy_enable;
    end
  end

  property p_ends;
    cut |-> !trdy_enable;
  endproperty

  if (RDI_IS_DUT) begin : g_dut
    assert_rdi_gate_cut_gate_closed_until_active_ends: assert property (p_ends);
  end else begin : g_env
    assume_rdi_gate_cut_gate_closed_until_active_ends: assume property (p_ends);
  end

  // Word starts after the gate fell, not in the cycle in which it falls
  if (GATE_COPY_IS_DELAYED) begin : g_lags
    cover_rdi_gate_cut_late_offer: cover property (
        active && !trdy_enable && trdy_open && !offer ##1
        active && !trdy_enable && trdy_open && offer
    );
  end

endmodule
