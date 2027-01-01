// Checks that the Adapter takes FDI to Active once everything around it
// cooperates from some cycle on, whatever happened before. A Retrain may have
// cut the handshake anywhere, also directly after its last message.

module adapter_progress_fv
  import spec_fdi_pkg::*;
(
  input logic clk,
  input logic rst,

  // Undriven. It rises in the cycle from which everything cooperates, so every
  // cycle is covered. While it is 0, nothing below is assumed.
  input logic settled,
  input logic [3:0] rdi_sts,
  input logic rdi_stallreq,
  input logic rdi_linkerror,
  input logic rdi_trainerror,
  input logic [3:0] fdi_sts,
  input logic [3:0] fdi_req,
  input logic fdi_linkerror,
  input logic internal_fatal,
  input logic link_down_error,
  input logic link_reset,
  input logic retrain,

  // Messages between the Adapters
  input logic rx_parity_error,
  input logic rx_down_request,
  input logic rx_req_active,
  input logic rx_rsp_active,
  input logic our_active_open,
  input logic their_active_seen,

  // Exchange of the current Link
  input logic caps_seen,
  input logic caps_agree,
  input logic raw_format_on,
  input logic exchange_done
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  wire fdi_active = is_active(fdi_sts);
  wire fdi_waits = fdi_sts inside {STS_RESET, STS_RETRAIN};

  assume_adapter_progress_settled_stays: assume property (settled |=> settled);

  // If the Adapter itself takes the Link down, FDI doesn't have to reach
  // Active. adapter_errors_fv checks the reasons for that.
  logic gave_up;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) gave_up <= 1'b0;
    else gave_up <= gave_up || settled && rdi_linkerror;
  end
  wire fair = settled && !gave_up && !rdi_linkerror;

  // RDI stays Active, so it starts no stall
  assume_adapter_progress_rdi_active: assume property (
      fair |-> rdi_sts == STS_ACTIVE && !$rose(rdi_stallreq)
  );

  // No side requests the end of the Link, and no error occurs
  assume_adapter_progress_no_error: assume property (
      fair |-> !rdi_trainerror && !fdi_linkerror && !internal_fatal &&
        !link_down_error && !link_reset && !retrain && !rx_parity_error &&
        !rx_down_request
  );

  // The Protocol Layer requests only Active, with a NOP before it
  assume_adapter_progress_protocol_request: assume property (
      fair |-> fdi_req inside {REQ_NOP, REQ_ACTIVE}
  );

  assume_adapter_progress_protocol_requests: assume property (
      fair && fdi_waits |-> s_eventually (!fdi_waits || !fair ||
        fdi_req == REQ_ACTIVE && $past(fdi_req) == REQ_NOP ||
        fdi_req == REQ_ACTIVE && $past(fdi_sts == STS_RETRAIN, 2))
  );

  // Remote has and advertises the same capabilities
  assume_adapter_progress_raw_format: assume property (fair |-> raw_format_on);

  assume_adapter_progress_caps_come: assume property (
      fair |-> s_eventually (caps_seen || !fair)
  );

  assume_adapter_progress_caps_agree: assume property (fair && caps_seen |-> caps_agree);

  // The remote requests Active unless its last request still counts, and it
  // answers each request
  assume_adapter_progress_remote_requests: assume property (
      fair && exchange_done && !fdi_active && !their_active_seen |->
        s_eventually (rx_req_active || fdi_active || !fair)
  );

  assume_adapter_progress_remote_answers: assume property (
      fair && our_active_open |-> s_eventually (rx_rsp_active || !fair)
  );

  assert_adapter_progress_reaches_active: assert property (
      settled && fdi_waits |-> s_eventually (fdi_active || gave_up)
  );

  // Out of LinkReset or Disabled RDI would have to move first, so those states
  // have their own checks
  cover_adapter_progress_first_bring_up: cover property (
      $rose(settled) && fdi_sts == STS_RESET ##[1:$] settled && fdi_active
  );

  cover_adapter_progress_after_retrain: cover property (
      rdi_sts == STS_RETRAIN && fdi_sts == STS_RESET ##[1:$]
        $rose(settled) && fdi_sts == STS_RESET ##[1:$] settled && fdi_active
  );

  cover_adapter_progress_out_of_retrain: cover property (
      $rose(settled) && fdi_sts == STS_RETRAIN ##[1:$] settled && fdi_active
  );

endmodule
