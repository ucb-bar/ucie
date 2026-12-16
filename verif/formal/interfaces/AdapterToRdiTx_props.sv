// What the adapter promises the PHY on the RDI transmit side. The PHY's TX
// targets assume it, and the adapter's own target will assert it.

module AdapterToRdiTx_props #(
  parameter bit ADAPTER_IS_DUT = 1'b1,
  parameter int W = 8
) (
  input logic clk,
  input logic rst,
  input logic lp_irdy,
  input logic lp_valid,
  input logic [W-1:0] lp_data,
  input logic pl_trdy,
  // The PHY dropped the transfer, so the offer may go
  input logic clear
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  logic offer;
  assign offer = lp_irdy && lp_valid;

  // An offer stays up until pl_trdy takes it
  property p_hold_offer;
    offer && !pl_trdy |=> offer || clear;
  endproperty
  // And its lp_data with it
  property p_hold_data;
    offer && !pl_trdy |=> clear || $stable(lp_data);
  endproperty

  if (ADAPTER_IS_DUT) begin : g_adapter
    assert_rdi_hold_offer: assert property (p_hold_offer);
    assert_rdi_hold_data: assert property (p_hold_data);
  end else begin : g_phy
    assume_rdi_hold_offer: assume property (p_hold_offer);
    assume_rdi_hold_data: assume property (p_hold_data);
  end

endmodule
