// Checks three timers of the Adapter at their spec lengths. The Adapter's own
// targets shorten them so that a proof reaches their end, and check what
// depends on them. Here each part runs alone with free inputs. No proof can
// cover 16 ms cycle by cycle, so adapter_timers_inv ties each counter of the
// design to one of these.

module adapter_timers_fv
  import verif_cfg_pkg::*, sideband_packet_pkg::*;
#(
  // "at least 2us after receiving" the PMNAK
  parameter int RETRY_WAIT_CYCLES = 2 * CLOCKS_PER_US,

  // "remains this way for 1us after receiving" the request
  parameter int PMNAK_WAIT_CYCLES = CLOCKS_PER_US,

  // "minimum residency time in LinkError of 16 ms"
  parameter int LINKERROR_CYCLES = 16_000 * CLOCKS_PER_US,
  parameter int WIDTH = $clog2(LINKERROR_CYCLES + 2)
) (
  input logic clk,
  input logic rst,

  // Block that sends requests to the remote's Adapter. The requested states
  // are inputs, and `tx_left` reports a queued message once it is on RDI.
  input logic req_reqActive,
  input logic req_reqLinkReset,
  input logic req_reqDisable,
  input logic req_reqL1,
  input logic req_reqL2,
  input logic req_activeAllowed,
  input logic req_peerAskedPm,
  input logic req_clearPm,
  input logic req_tx_valid,
  input logic req_tx_rdy,
  input packet_t req_tx_bits,
  input logic req_tx_left_valid,
  input logic [63:0] req_tx_left_bits,
  input logic req_tx_dropped,
  input logic req_rx_valid,
  input packet_t req_rx_bits,

  // Block that answers the remote's Adapter
  input logic [3:0] rsp_lsmState,
  input logic rsp_downAllowed,

  // High while the Link is down, which clears the remote's pending request
  input logic rsp_clearPending,
  input logic rsp_tx_valid,
  input logic rsp_tx_rdy,
  input packet_t rsp_tx_bits,
  input logic rsp_tx_left_valid,
  input logic [63:0] rsp_tx_left_bits,
  input logic rsp_tx_dropped,
  input logic rsp_rx_valid,
  input packet_t rsp_rx_bits,

  // FDI state machine
  input logic [3:0] fdi_plStateSts,
  input logic [3:0] fdi_lpStateReq,
  input logic fdi_lpLinkError,
  input logic fdi_internalLinkError,
  input logic fdi_rdiLpLinkError,
  input logic [3:0] fdi_rdiPlStateSts,
  input logic fdi_rxDeactive,
  input logic fdi_linkErrorRecoveryReady
);
  import spec_fdi_pkg::STS_LINKERROR, spec_fdi_pkg::REQ_ACTIVE,
    spec_fdi_pkg::is_active;

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  function automatic logic is_power_req(packet_t p);
    return is_msg(p, CODE_ADAPTER0_REQ, SUB_L1) ||
      is_msg(p, CODE_ADAPTER0_REQ, SUB_L2);
  endfunction

  //////////////////////////////////
  // Power state retry after 2 us //
  //////////////////////////////////
  logic power_open, power_left, power_is_l2;
  wire power_req_offered = req_tx_valid && is_power_req(req_tx_bits);
  wire power_refused = req_rx_valid && power_left &&
    is_msg(req_rx_bits, CODE_ADAPTER0_RSP, SUB_PMNAK) &&
    msginfo(req_rx_bits) == INFO_REGULAR;
  wire power_accepted = req_rx_valid && power_left &&
    is_msg(req_rx_bits, CODE_ADAPTER0_RSP, power_is_l2 ? SUB_L2 : SUB_L1) &&
    msginfo(req_rx_bits) == INFO_REGULAR;

  // Only a response to a request that was sent counts
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {power_open, power_left, power_is_l2} <= '0;
    end else begin
      if (power_req_offered && req_tx_rdy) begin
        power_open <= 1'b1;
        power_is_l2 <= msgsubcode(req_tx_bits) == SUB_L2;
      end
      if (power_open && req_tx_left_valid &&
          is_msg(packet_t'(req_tx_left_bits), CODE_ADAPTER0_REQ,
                 power_is_l2 ? SUB_L2 : SUB_L1)) power_left <= 1'b1;
      if (power_refused || power_accepted || req_clearPm) begin
        {power_open, power_left} <= '0;
      end
    end
  end

  // Whole clocks since the PMNAK. A request from the remote ends the wait.
  logic retry_waits;
  logic [WIDTH-1:0] nak_age;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      retry_waits <= 1'b0;
      nak_age <= '0;
    end else if (power_refused) begin
      retry_waits <= 1'b1;
      nak_age <= WIDTH'(1);
    end else if (req_peerAskedPm ||
        nak_age == WIDTH'(RETRY_WAIT_CYCLES - 1)) begin
      retry_waits <= 1'b0;
      nak_age <= '0;
    end else if (retry_waits) nak_age <= nak_age + 1'b1;
  end

  assert_adapter_timers_no_power_req_during_retry_wait: assert property (
      retry_waits |-> !power_req_offered
  );

  // One cycle after the end of the wait the request is offered, unless another
  // request is open or requested
  logic [1:0] queued;
  for (genvar l2 = 0; l2 < 2; l2++) begin : g_queued
    localparam logic [7:0] SUB = l2 ? SUB_L2 : SUB_L1;
    always_ff @(posedge clk or posedge rst) begin
      if (rst) queued[l2] <= 1'b0;
      else if (req_tx_valid && req_tx_rdy &&
               is_msg(req_tx_bits, CODE_ADAPTER0_REQ, SUB)) queued[l2] <= 1'b1;
      else if (req_tx_dropped || req_tx_left_valid &&
               is_msg(packet_t'(req_tx_left_bits), CODE_ADAPTER0_REQ, SUB)) begin
        queued[l2] <= 1'b0;
      end
    end
  end

  // Set by any other request since the reset, as that request could still be
  // open
  logic other_req_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) other_req_seen <= 1'b0;
    else if (req_tx_valid && !is_power_req(req_tx_bits) || req_tx_left_valid &&
             !is_power_req(packet_t'(req_tx_left_bits))) other_req_seen <= 1'b1;
  end

  assert_adapter_timers_power_req_after_retry_wait: assert property (
      !retry_waits ##1 !retry_waits && !power_refused && !power_open &&
        !other_req_seen && !req_reqActive && !req_reqLinkReset &&
            !req_reqDisable &&
        (req_reqL1 || req_reqL2) && !queued[req_reqL2] && req_activeAllowed
      |-> power_req_offered
  );

  cover_adapter_timers_retry_wait_lifted_by_remote: cover property (
      retry_waits && req_peerAskedPm ##1 power_req_offered
  );

  cover_adapter_timers_refused_twice: cover property (
      power_refused ##[1:$] power_refused
  );

  ////////////////////////////////
  // PMNAK after 1 us in Active //
  ////////////////////////////////
  wire remote_power_req = rsp_rx_valid && is_power_req(rsp_rx_bits);
  wire pmnak_offered = rsp_tx_valid &&
    is_msg(rsp_tx_bits, CODE_ADAPTER0_RSP, SUB_PMNAK);
  wire power_resp_offered = pmnak_offered || rsp_tx_valid &&
    (is_msg(rsp_tx_bits, CODE_ADAPTER0_RSP, SUB_L1) ||
     is_msg(rsp_tx_bits, CODE_ADAPTER0_RSP, SUB_L2));

  // "The time is only counted during all the relevant state machines being in
  // Active state"
  logic answer_owed, pmnak_queued;
  logic [WIDTH-1:0] active_time;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      answer_owed <= 1'b0;
      active_time <= '0;
      pmnak_queued <= 1'b0;
    end else begin
      if (remote_power_req) begin
        answer_owed <= 1'b1;
        active_time <= '0;
      end else begin
        if (power_resp_offered && rsp_tx_rdy) answer_owed <= 1'b0;
        if (is_active(rsp_lsmState) && active_time != WIDTH'(PMNAK_WAIT_CYCLES)) begin
          active_time <= active_time + 1'b1;
        end
      end
      if (rsp_clearPending) answer_owed <= 1'b0;
      if (pmnak_offered && rsp_tx_rdy) pmnak_queued <= 1'b1;
      else if (rsp_tx_dropped || rsp_tx_left_valid &&
               is_msg(packet_t'(rsp_tx_left_bits), CODE_ADAPTER0_RSP,
                      SUB_PMNAK)) pmnak_queued <= 1'b0;
    end
  end

  // Remote has only one request open, so the next one arrives after the
  // answer to the last one has left
  assume_adapter_timers_remote_one_req_at_a_time: assume property (
      remote_power_req |-> !answer_owed && !pmnak_queued
  );

  assert_adapter_timers_pmnak_not_early: assert property (
      pmnak_offered && is_active(rsp_lsmState) |->
        active_time >= WIDTH'(PMNAK_WAIT_CYCLES - 1)
  );

  // PMNAK has another 1 us to be sent
  assert_adapter_timers_pmnak_offered_in_time: assert property (
      answer_owed && is_active(rsp_lsmState) && rsp_downAllowed &&
        active_time == WIDTH'(PMNAK_WAIT_CYCLES) && !pmnak_queued |->
            pmnak_offered
  );

  cover_adapter_timers_pmnak_time_stops_outside_active: cover property (
      answer_owed && is_active(rsp_lsmState) ##1
        answer_owed && !is_active(rsp_lsmState) ##1
        answer_owed && is_active(rsp_lsmState)
  );

  //////////////////////////////////
  // LinkError residency of 16 ms //
  //////////////////////////////////
  wire in_error = fdi_plStateSts == STS_LINKERROR;

  // Whole clocks in LinkError so far
  logic [WIDTH-1:0] stayed;
  always_ff @(posedge clk or posedge rst) begin
    if (rst || !in_error) stayed <= '0;
    else if (stayed != WIDTH'(LINKERROR_CYCLES)) stayed <= stayed + 1'b1;
  end

  assert_adapter_timers_linkerror_min_time: assert property (
      $past(in_error) && !in_error |-> stayed == WIDTH'(LINKERROR_CYCLES)
  );

  // PHY has its own timer too, and it receives the request to leave only
  // after this one has expired
  assert_adapter_timers_linkerror_exit_not_early: assert property (
      fdi_linkErrorRecoveryReady |-> stayed >= WIDTH'(LINKERROR_CYCLES - 1)
  );

  assert_adapter_timers_linkerror_exit_ready: assert property (
      in_error && stayed == WIDTH'(LINKERROR_CYCLES) && !fdi_lpLinkError &&
        !fdi_internalLinkError && !fdi_rdiLpLinkError &&
        fdi_rdiPlStateSts == STS_LINKERROR && fdi_lpStateReq == REQ_ACTIVE &&
        fdi_rxDeactive |-> fdi_linkErrorRecoveryReady
  );

  cover_adapter_timers_linkerror_entered: cover property (
      in_error ##1 in_error
  );

endmodule
