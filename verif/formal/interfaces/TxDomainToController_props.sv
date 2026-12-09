// What the TX domain promises its controller. Both domain targets assert it, in
// Active and in training, and mainband_tx_controller assumes it. The properties
// have no trigger, since each domain target sees only one side of clear.

module TxDomainToController_props #(
  parameter bit DOMAIN_IS_DUT = 1'b1,
  parameter int LFSR_W = 1
) (
  input logic clk,
  input logic rst,
  input logic valid,
  input logic ready,
  input logic [LFSR_W-1:0] lfsr,
  input logic clear,
  input logic active,
  input logic park,
  input logic offer
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Set from the second cycle out of reset, so a look back never reaches
  // into it
  logic live;
  always_ff @(posedge clk or posedge rst)
    if (rst) live <= 1'b0;
    else live <= 1'b1;

  // The scrambler steps only when a word leaves, so it holds while one is
  // stalled
  property p_lfsr_held;
    !(live && $past(valid && !ready)) || $stable(lfsr);
  endproperty
  // clear is high exactly outside Active
  property p_clear;
    clear == !active;
  endproperty
  // A park only comes in Active, on a word that is not sent
  property p_park;
    !park || active && !(valid && ready);
  endproperty
  // RDI is gated under clear, so no offer gets in
  property p_offer;
    !(clear && offer);
  endproperty

  if (DOMAIN_IS_DUT) begin : g_domain
    assert_tdc_lfsr_held: assert property (p_lfsr_held);
    assert_tdc_clear: assert property (p_clear);
    assert_tdc_park: assert property (p_park);
    assert_tdc_offer: assert property (p_offer);
  end else begin : g_controller
    assume_tdc_lfsr_held: assume property (p_lfsr_held);
    assume_tdc_clear: assume property (p_clear);
    assume_tdc_park: assume property (p_park);
    assume_tdc_offer: assume property (p_offer);
  end

endmodule
