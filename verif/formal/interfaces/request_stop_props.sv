// Once RDI is in neither Active nor Retrain, the Adapter stops requesting
// registers of the other die. The Adapter is under test in d2d_adapter. The
// sideband channel of the PHY needs this so that nothing old remains when a new
// Link trains.

module request_stop_props #(
  parameter bit ADAPTER_IS_DUT = 1'b1
) (
  input logic clk,
  input logic rst,
  input logic [3:0] rdi_sts,

  // First phase of a register request on lp_cfg
  input logic request_starts
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam logic [3:0] STS_RESET = 4'b0000, STS_ACTIVE = 4'b0001,
    STS_PMNAK = 4'b0011, STS_LINKRESET = 4'b1001, STS_LINKERROR = 4'b1010,
    STS_RETRAIN = 4'b1011, STS_DISABLED = 4'b1100;
  wire is_link_up = rdi_sts inside {STS_ACTIVE, STS_PMNAK, STS_RETRAIN};
  logic was_link_up;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) was_link_up <= 1'b0;
    else was_link_up <= is_link_up;
  end

  // Request already in flight to the pins as the Link went down appears in
  // the first cycle after that, and none later until the next Link is up. In
  // Retrain the Link still exists, so a waiting request may be sent at any
  // time.
  property p_while_link_down;
    !is_link_up && !was_link_up |-> !request_starts;
  endproperty

  // Its credits restart as RDI goes from RESET to Active, so a request sent in
  // RESET would belong to no Link
  property p_in_reset_state;
    rdi_sts == STS_RESET |-> !request_starts;
  endproperty
  if (ADAPTER_IS_DUT) begin : g_adapter
    assert_register_req_none_while_link_down: assert property (
        p_while_link_down
    );

    assert_register_req_none_in_reset_state: assert property (p_in_reset_state);
  end else begin : g_channel
    assume_register_req_none_while_link_down: assume property (
        p_while_link_down
    );

    assume_register_req_none_in_reset_state: assume property (p_in_reset_state);
  end

  cover_register_req_sent_in_retrain: cover property (
      rdi_sts == STS_RETRAIN && request_starts
  );

  cover_register_req_sent_in_linkreset: cover property (
      rdi_sts == STS_LINKRESET && request_starts
  );

  cover_register_req_sent_in_disabled: cover property (
      rdi_sts == STS_DISABLED && request_starts
  );

  cover_register_req_sent_in_linkerror: cover property (
      rdi_sts == STS_LINKERROR && request_starts
  );

endmodule
