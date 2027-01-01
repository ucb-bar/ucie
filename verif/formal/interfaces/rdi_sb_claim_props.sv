// RDI controller takes a sideband packet only when one is offered, and only
// an RDI Link Management message, so the LTSM receives the rest. rdi_controller
// asserts this and logical_phy assumes it.

module rdi_sb_claim_props #(
  parameter bit RDI_IS_DUT = 1'b1
) (
  input logic clk,
  input logic rst,
  input logic rx_ready,
  input logic rx_valid,
  input logic [127:0] rx_data
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  property p_messages;
    rx_ready |-> rx_valid && rx_data[21:14] inside {8'h01, 8'h02};
  endproperty

  if (RDI_IS_DUT) begin : g_dut
    assert_rdi_sideband_accepts_only_link_management_messages: assert property (
        p_messages
    );
  end else begin : g_env
    assume_rdi_sideband_accepts_only_link_management_messages: assume property (
        p_messages
    );
  end

endmodule
