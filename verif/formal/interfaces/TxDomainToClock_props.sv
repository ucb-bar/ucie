// What the TX domain promises its clock waveform. mainband_tx_domain asserts it
// in Active and mainband_clock_waveform assumes it. It does not hold in
// training, where the LTSM may end a request while its word is stalled, so the
// training target checks the clock directly.

module TxDomainToClock_props #(
  parameter bit DOMAIN_IS_DUT = 1'b1
) (
  input logic clk,
  input logic rst,
  input logic tx_demand,
  input logic analog_ready,
  input logic predrive_word
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Set from the second cycle out of reset, so a look back never reaches
  // into it
  logic live;
  always_ff @(posedge clk or posedge rst)
    if (rst) live <= 1'b0;
    else live <= 1'b1;

  // A word is demanded until it leaves. The pre-drive word does not count.
  property p_demand;
    !(live && $past(tx_demand && !(analog_ready && !predrive_word))) ||
      tx_demand;
  endproperty

  if (DOMAIN_IS_DUT) begin : g_domain
    assert_tdk_demand: assert property (p_demand);
  end else begin : g_clock
    assume_tdk_demand: assume property (p_demand);
  end

endmodule
