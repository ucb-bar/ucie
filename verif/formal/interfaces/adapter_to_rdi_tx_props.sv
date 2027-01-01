// Adapter's guarantees to the PHY on the RDI transmit side. The TX targets of
// the PHY assume them, and d2d_adapter asserts them.

module adapter_to_rdi_tx_props #(
  parameter bit ADAPTER_IS_DUT = 1'b1,

  // Data of a waiting word doesn't change. The spec shows this only in a
  // figure, so it is the sender's choice.
  parameter bit DATA_IS_HELD = 1'b1,
  parameter int W = 8
) (
  input logic clk,
  input logic rst,
  input logic lp_irdy,
  input logic lp_valid,
  input logic [W-1:0] lp_data,
  input logic pl_trdy,

  // High when the PHY drops the transfer, which allows the offer to end
  input logic clear
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  logic offer;
  assign offer = lp_irdy && lp_valid;

  // Offer is held until `pl_trdy` accepts it
  property p_offer_held_until_accepted;
    offer && !pl_trdy |=> offer || clear;
  endproperty

  // `lp_data` is held for the same time
  property p_data_held_until_accepted;
    offer && !pl_trdy |=> clear || $stable(lp_data);
  endproperty

  if (ADAPTER_IS_DUT) begin : g_adapter
    assert_rdi_tx_offer_held_until_accepted: assert property (
        p_offer_held_until_accepted
    );
    if (DATA_IS_HELD) begin : g_data
      assert_rdi_tx_data_held_until_accepted: assert property (
          p_data_held_until_accepted
      );
    end
  end else begin : g_phy
    assume_rdi_tx_offer_held_until_accepted: assume property (
        p_offer_held_until_accepted
    );
    if (DATA_IS_HELD) begin : g_data
      assume_rdi_tx_data_held_until_accepted: assume property (
          p_data_held_until_accepted
      );
    end
  end

endmodule
