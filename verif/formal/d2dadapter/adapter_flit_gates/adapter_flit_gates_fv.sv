// Checks how the Adapter drives its mainband with flit formats. It proves what
// adapter_mainband assumes about the gates, and the effect of the gates on FDI
// and RDI.

module adapter_flit_gates_fv
  import verif_cfg_pkg::*;
  import spec_fdi_pkg::*;
#(
  // Clocks until a stall of RDI halts the flits, and from their end to the
  // acknowledge. The spec gives no number, but only the wait for the end of a
  // flit should take time.
  parameter int HALT_CLOCKS = 8,
  parameter int ACK_CLOCKS = 8,
  parameter int RETRAIN_CLOCKS = 8
) (
  input logic clk,
  input logic rst,

  // Mainband
  input logic tx_gate,
  input logic tx_sink,
  input logic rx_wanted,
  input logic [6:3] format_256b,
  input logic ready,
  input logic tx_shut,
  input logic rx_shut,
  input logic flit_error,

  // High also after a stall has ended, and used in Raw Format too
  input logic ask_shut,

  // Adapter
  input logic fdi_plInbandPres,
  input logic [3:0] fdi_plStateSts,
  input logic [3:0] fdi_plProtocol,
  input logic [3:0] fdi_plProtocolFlitFmt,
  input logic fdi_plProtocolVld,
  input logic fdi_plStallReq,
  input logic [3:0] rdi_plStateSts,
  input logic rdi_plStallReq,
  input logic rdi_lpStallAck,
  input logic regs_rawFormatEnable,
  input logic [4:0] regs_flit_formatEnable,
  input logic regs_flit_lostFlit,
  input logic [63:0] own_caps,

  // Retry
  input logic retry_on,
  input logic retry_clear,
  input logic [7:0] settings_flitTime,
  input logic payload_open,
  input logic may_start,
  input logic gives_up,

  // Flit whose last word is missing
  input logic lost_word,
  input logic may_cut,
  input logic [23:0] flit_timeout,
  input logic [23:0] timeout_reg,
  input logic [3:0] rdi_lpStateReq
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  wire gates_wanted = tx_gate || tx_sink || rx_wanted;
  logic [6:2] format;
  assign format[6:3] = format_256b;
  if (FORMATS[2]) begin : g_68b
    assign format[2] =
      D2DAdapterView.dut.d2dMainband.io_state_flit_format_flit68;
  end else assign format[2] = 1'b0;
  wire raw = format == '0;

  /////////////////////////
  // Mainband gate rules //
  /////////////////////////
  assert_adapter_mainband_only_built_format_selected: assert property ($onehot0(format) &&
    (format & ~5'(FORMATS >> 2)) == '0);

  assert_adapter_mainband_gates_open_only_when_ready: assert property (
      ##1 $rose(gates_wanted) |-> $past(ready)
  );

  assert_adapter_mainband_format_stable_while_open: assert property (
      ##1 gates_wanted |-> $stable(format)
  );

  assert_adapter_mainband_retry_stable_while_open: assert property (
      ##1 gates_wanted |-> $stable(retry_on)
  );

  assert_adapter_mainband_retry_only_with_flit_format: assert property (retry_on |-> !raw);

  assert_adapter_mainband_flit_time_not_zero: assert property (settings_flitTime != 0);
  wire flits_wanted = tx_gate || rx_wanted || !raw && tx_sink;

  // Sequence numbers are cleared by a reset, or with both sides shut in the
  // cycle before
  assert_adapter_mainband_gates_shut_during_number_reset: assert property (
      retry_clear |-> !flits_wanted && ($past(rst) ||
      $past(!tx_gate && !rx_wanted && tx_shut && rx_shut))
  );

  assert_adapter_mainband_no_flits_in_cycle_after_number_reset: assert property (
      retry_clear |=> !flits_wanted
  );
  logic fresh, retry_used;
  logic [$bits(format)-1:0] used;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      fresh <= 1'b1;
      {used, retry_used} <= '0;
    end else begin
      fresh <= retry_clear || fresh && !gates_wanted;
      if (gates_wanted) {used, retry_used} <= {format, retry_on};
    end
  end

  assert_adapter_mainband_format_change_needs_number_reset: assert property (
      ##1 $rose(gates_wanted) && !$past(fresh) |->
      {format, retry_on} == {used, retry_used}
  );

  assert_adapter_mainband_rx_opens_only_when_shut: assert property (
      ##1 $rose(rx_wanted) |-> $past(rx_shut)
  );

  assert_adapter_mainband_sink_and_gate_mutually_exclusive: assert property (!(tx_gate && tx_sink));

  assert_adapter_mainband_sink_held_until_tx_shut: assert property (
      !raw && tx_sink && !tx_shut |=> tx_sink
  );

  /////////
  // FDI //
  /////////
  // Format number of the spec, where Raw Format is 1
  wire [3:0] number = raw ? FORMAT_RAW : format[2] ? 4'd2 :
    format[3] ? 4'd3 : format[4] ? 4'd4 : format[5] ? 4'd5 : 4'd6;

  assert_flit_gates_fdi_format_matches_exchange: assert property (
      fdi_plProtocolVld |-> fdi_plProtocolFlitFmt == number &&
      fdi_plProtocol == PROTOCOL_STREAMING
  );

  // Format is valid before Active, as the Protocol Layer samples it in
  // Reset. It drops on entry to Reset and returns with `pl_inband_pres`.
  assert_flit_gates_format_reported_with_presence: assert property (
      (fdi_plInbandPres && fdi_plStateSts == STS_RESET) [*3] |->
        fdi_plProtocolVld
  );

  assert_flit_gates_format_valid_in_active: assert property (
      fdi_plStateSts == STS_ACTIVE |-> fdi_plProtocolVld
  );

  // With flits FDI stalls only for PM, which is never entered
  assert_flit_gates_no_fdi_stall_in_flit_mode: assert property (!raw |-> !fdi_plStallReq);

  // Protocol Layer may stop inside a flit once the status has left Active,
  // so the status change waits for the end of the flit
  assert_flit_gates_state_change_waits_for_flit_end: assert property (
      ##1 !raw && $past(is_active(fdi_plStateSts)) &&
      !is_active(fdi_plStateSts) |-> $past(tx_shut)
  );

  // RDI accepts no data after it has left Active. FDI has to finish a flit that
  // has started, so the sink accepts the rest of it.
  assert_flit_gates_rest_of_flit_accepted: assert property (
      (!raw && !tx_shut && is_active(fdi_plStateSts) &&
       !is_active(rdi_plStateSts)) [*3] |-> tx_sink
  );

  /////////
  // RDI //
  /////////
  // The Physical Layer may only be stalled between two flits
  assert_flit_gates_stall_ack_only_between_flits: assert property (
      $rose(rdi_lpStallAck) |-> $past(tx_shut) && !tx_gate
  );

  assert_flit_gates_tx_shut_during_stall_ack: assert property (rdi_lpStallAck &&
    rdi_plStallReq && rdi_plStateSts == STS_ACTIVE |-> tx_shut && !tx_gate);

  // Acknowledge is given in time. adapter_mainband proves that a flit ends.
  wire stalls = rdi_plStallReq && rdi_plStateSts == STS_ACTIVE;

  // Counted here, as the proof facts need the number of clocks so far
  wire halts = !raw && stalls;
  wire answers = halts && tx_shut && !tx_gate && ask_shut;
  int halts_for, answers_for, lets_go_for;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      halts_for <= 0;
      answers_for <= 0;
      lets_go_for <= 0;
    end else begin
      halts_for <= !halts ? 0 : halts_for + int'(halts_for < HALT_CLOCKS);
      answers_for <= !answers ? 0 :
        answers_for + int'(answers_for < ACK_CLOCKS);
      lets_go_for <= rdi_plStallReq || !rdi_lpStallAck ? 0 :
        lets_go_for + int'(lets_go_for < ACK_CLOCKS);
    end
  end

  assert_flit_gates_tx_gated_in_time_after_stall: assert property (
      halts && halts_for >= HALT_CLOCKS - 1 |-> !tx_gate
  );

  assert_flit_gates_stall_ack_asserted_in_time: assert property (
      answers && answers_for >= ACK_CLOCKS - 1 |-> rdi_lpStallAck
  );

  // Acknowledge is released after the request
  assert_flit_gates_stall_ack_cleared_in_time: assert property (lets_go_for < ACK_CLOCKS);

  ///////////
  // Retry //
  ///////////
  // Payload is sent only with FDI and RDI in Active. Before that the gate opens
  // only to answer the remote.
  assert_flit_gates_payload_only_in_active: assert property (
      payload_open |-> is_active(fdi_plStateSts) &&
      rdi_plStateSts == STS_ACTIVE
  );

  assert_flit_gates_may_start_only_in_active: assert property (
      may_start |-> is_active(fdi_plStateSts) &&
      rdi_plStateSts == STS_ACTIVE
  );

  assert_flit_gates_tx_opens_early_for_remote_handshake: assert property (
      tx_gate && !is_active(fdi_plStateSts) |-> retry_on && !payload_open
  );

  // Sequence numbers restart after each Reset of RDI, with all gates shut
  // and before any gate opens again
  logic numbers_old;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) numbers_old <= 1'b0;
    else if (rdi_plStateSts == STS_RESET) numbers_old <= 1'b1;
    else if (retry_clear) numbers_old <= 1'b0;
  end

  assert_flit_gates_new_link_resets_sequence_numbers: assert property (
      ##1 $rose(tx_gate || rx_wanted) && retry_on |-> !$past(numbers_old)
  );

  // Error that Retry can't correct causes a Retrain, unless the Link leaves
  // Active first. A lost word of a Link that has ended doesn't retrain the next
  // Link.
  logic ended;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      ended <= 1'b0;
    end else begin
      ended <= !(fdi_plStateSts inside {STS_LINKRESET, STS_DISABLED,
        STS_LINKERROR}) && (ended || rdi_plStateSts inside {STS_LINKRESET,
        STS_DISABLED, STS_LINKERROR});
    end
  end

  // Clocks since Retry gave up while no Retrain has been requested
  wire retrain_asked = rdi_lpStateReq != REQ_ACTIVE ||
    rdi_plStateSts != STS_ACTIVE;
  int gave_up_for;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) gave_up_for <= 0;
    else if (gave_up_for != 0 && !retrain_asked) begin
      gave_up_for <= gave_up_for + int'(gave_up_for < RETRAIN_CLOCKS);
    end else begin
      gave_up_for <= int'(retry_on && gives_up &&
        rdi_plStateSts == STS_ACTIVE && !ended);
    end
  end

  assert_flit_gates_retry_failure_requests_retrain: assert property (
      gave_up_for != 0 |-> gave_up_for < RETRAIN_CLOCKS || retrain_asked
  );

  //////////////////////
  // Receive flit end //
  //////////////////////
  // A flit that started before a Retrain ends with the first edges of the
  // training. This is complete before FDI enters Retrain and before Active is
  // requested from RDI again.
  logic rx_was_shut;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      rx_was_shut <= 1'b0;
    end else begin
      rx_was_shut <= rdi_plStateSts == STS_RETRAIN &&
        (rx_was_shut || rx_shut);
    end
  end

  // Each Retrain shuts the gate, with or without the agreement of the Protocol
  // Layer. The gate stays shut until the mainband has followed.
  logic in_retrain_q, shut_owed;
  wire retrain_begins = rdi_plStateSts == STS_RETRAIN && !in_retrain_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {in_retrain_q, shut_owed} <= '0;
    end else begin
      in_retrain_q <= rdi_plStateSts == STS_RETRAIN;
      shut_owed <= (retrain_begins || shut_owed) && !rx_shut;
    end
  end

  assert_flit_gates_retrain_shuts_rx_gate: assert property (
      retrain_begins || shut_owed |-> !rx_wanted
  );

  assert_flit_gates_fdi_retrain_only_after_rx_shut: assert property (
      ##1 fdi_plStateSts == STS_RETRAIN && $past(is_active(fdi_plStateSts)) |->
      $past(rx_shut)
  );

  assert_flit_gates_rx_gate_shuts_in_retrain: assert property (
      ##1 rdi_plStateSts == STS_RETRAIN && $past(rdi_plStateSts) == STS_RETRAIN &&
      $rose(rdi_lpStateReq == REQ_ACTIVE) |-> $past(rx_was_shut || rx_shut)
  );

  // Flit may be released without its end only after the Link has ended, and
  // this is no error. RDI can be in Reset again before FDI has followed.
  wire rdi_ended = rdi_plStateSts inside {STS_LINKRESET, STS_DISABLED,
                                          STS_LINKERROR};
  logic link_ended;
  logic [3:0] rdi_status_q;
  wire fdi_ended = fdi_plStateSts inside {STS_LINKRESET, STS_DISABLED,
                                          STS_LINKERROR};
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {link_ended, rdi_status_q} <= '0;
    end else begin
      rdi_status_q <= rdi_plStateSts;
      link_ended <= !fdi_ended &&
        (link_ended || rdi_ended && rdi_plStateSts != rdi_status_q);
    end
  end

  assert_flit_gates_may_cut_only_after_link_end: assert property (may_cut |->
    fdi_plStateSts == STS_LINKERROR || rdi_ended || link_ended);

  assert_flit_gates_may_cut_after_link_end: assert property (
      fdi_plStateSts == STS_LINKERROR || rdi_ended ||
      link_ended && !fdi_ended |-> may_cut
  );

  assert_flit_gates_flit_timeout_from_register: assert property (flit_timeout == timeout_reg);

  ///////////////
  // Registers //
  ///////////////
  // The capability bits, with all others 0. Retry is always advertised with the
  // formats.
  assert_flit_gates_local_capabilities_advertised: assert property (own_caps == (64'hb0 |
    64'(regs_rawFormatEnable) |
    64'(regs_flit_formatEnable & 5'(FORMATS >> 2)) << 23));

  assert_flit_gates_lost_flit_reported: assert property (regs_flit_lostFlit == flit_error);

  ////////////
  // Covers //
  ////////////
  cover_flit_gates_flit_active: cover property (
      !raw && tx_gate && fdi_plStateSts == STS_ACTIVE
  );

  cover_flit_gates_ack: cover property (
      !raw && $rose(rdi_lpStallAck) ##[1:$] tx_gate
  );

  cover_flit_gates_sink: cover property (!raw && tx_sink);
  if (N_BYTES < 256) begin : g_several_beats
    cover_flit_gates_retrain_after_lost_word: cover property (lost_word ##[1:$]
      rdi_plStateSts == STS_RETRAIN && rx_shut ##[1:$]
      rdi_plStateSts == STS_ACTIVE && rx_wanted);
  end

endmodule

bind D2DAdapterView adapter_flit_gates_fv u_fv (
  .rst(dom_rst),
  .tx_gate(dut.d2dMainband.io_state_txGate),
  .tx_sink(dut.d2dMainband.io_state_txSink),
  .rx_wanted(dut.d2dMainband.io_state_rxWanted),
  .format_256b({dut.d2dMainband.io_state_flit_format_latOptOptional,
                dut.d2dMainband.io_state_flit_format_latOpt,
                dut.d2dMainband.io_state_flit_format_startHeader,
                dut.d2dMainband.io_state_flit_format_endHeader}),
  .ready(dut.d2dMainband.io_state_flit_ready),
  .tx_shut(dut.d2dMainband.io_state_txGateSettled &&
           !dut.d2dMainband.io_state_txGateCmd),
  .rx_shut(dut.d2dMainband.io_state_rxShut),
  .flit_error(dut.d2dMainband.io_state_flit_error),
  .ask_shut(dut.d2dMainband.io_state_txAskShut),
  .own_caps(dut.linkManager.io_adv_cap_payload),
  .retry_on(dut.d2dMainband.io_state_flit_retry_on),
  .retry_clear(dut.d2dMainband.io_state_flit_retry_clear),
  .settings_flitTime(dut.d2dMainband.io_state_flit_retry_settings_flitTime),
  .payload_open(dut.d2dMainband.io_state_flit_retry_payloadOpen),
  .may_start(dut.d2dMainband.io_state_flit_retry_mayStart),
  .gives_up(dut.d2dMainband.io_state_flit_retry_events_outOfTries ||
            dut.d2dMainband.io_state_flit_retry_events_handshakeFailed ||
            dut.d2dMainband.io_state_flit_retry_lostWord),
  .lost_word(dut.d2dMainband.io_state_flit_retry_lostWord),
  .may_cut(dut.d2dMainband.io_state_flit_mayCut),
  .flit_timeout(dut.d2dMainband.io_state_flit_timeoutCycles),
  .timeout_reg(dut.io_regs_timeoutCycles), .*);

// Checks the gates while the sequence numbers restart, as RetryControl relies
// on it
module retry_control_driver_props (
  input logic clk,
  input logic rst,
  input logic on,
  input logic busy,
  input logic all_shut
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // In Raw Format the sink may open, as no word has a sequence number
  assert_retry_control_gates_stay_shut_while_busy: assert property (
      on && busy && all_shut |=> all_shut || !busy || !on
  );

endmodule

bind RetryControl retry_control_driver_props u_driver (
  .clk(clock), .rst(reset), .on(io_on), .busy(io_busy), .all_shut(io_allShut));
