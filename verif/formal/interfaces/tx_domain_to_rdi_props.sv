// TX domain raises pl_trdy only on its copy of the RDI controller's gate,
// which passes through a Sync3 and may be one cycle late.
// mainband_tx_domain_trdy asserts this and logical_phy assumes it.

module tx_domain_to_rdi_props #(
  parameter bit DOMAIN_IS_DUT = 1'b1,

  // Set for the divided build, where the gate crosses a Sync3
  parameter bit HAS_SEPARATE_CLOCKS = 1'b1
) (
  input logic clk,
  input logic rst,
  input logic pl_trdy,
  input logic trdy_enable,
  input logic trdy_open
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Edges since reset, saturating at 4, so $past never looks into the reset
  logic [2:0] cycles_since_reset;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) cycles_since_reset <= '0;
    else if (cycles_since_reset != 3'd4) begin
      cycles_since_reset <= cycles_since_reset + 3'd1;
    end
  end

  // Copy equals the gate from 3 or 4 edges earlier, and is low until the
  // first value can have crossed
  property p_gate_copy_follows_gate;
    HAS_SEPARATE_CLOCKS ? (cycles_since_reset < 3'd3 ? !trdy_open
                      : trdy_open == $past(trdy_enable, 3) ||
                        (cycles_since_reset == 3'd4 ?
                            trdy_open == $past(trdy_enable, 4)
                                     : !trdy_open))
        : trdy_open == trdy_enable;
  endproperty

  // pl_trdy only while the copy is open, drain included
  property p_trdy_only_with_open_gate;
    pl_trdy |-> trdy_open;
  endproperty

  if (DOMAIN_IS_DUT) begin : g_dut
    assert_tx_domain_to_rdi_gate_copy_follows_gate: assert property (
        p_gate_copy_follows_gate
    );

    assert_tx_domain_to_rdi_trdy_only_with_open_gate: assert property (
        p_trdy_only_with_open_gate
    );
  end else begin : g_env
    assume_tx_domain_to_rdi_gate_copy_follows_gate: assume property (
        p_gate_copy_follows_gate
    );

    assume_tx_domain_to_rdi_trdy_only_with_open_gate: assume property (
        p_trdy_only_with_open_gate
    );
  end

endmodule
