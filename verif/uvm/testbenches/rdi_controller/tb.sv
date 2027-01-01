// Testbench of the RDI controller, between an Adapter agent and a remote that
// uses complete sideband packets
module tb;
  timeunit 1ns;
  timeprecision 1ps;

  import uvm_pkg::*;
  import layer_types_pkg::*;
  import sideband_packet_pkg::*;
  import rdi_controller_test_pkg::*;

  clock_reset_if clock_reset ();
  wire clock = clock_reset.clock;
  wire reset = clock_reset.reset;

  rdi_if rdi (
    .clock (clock),
    .reset (reset),
    .transmit_clock (),
    .receive_clock ()
  );
  logic ready_gate;
  logic receiver_hold;
  logic down_move_pending;
  logic transmitter_hold;

  phy_control_if control (
    .clock_requested (rdi.pl_clk_req),
    .clock_granted (rdi.pl_clk_req & rdi.lp_clk_ack),
    .clock_acknowledged (rdi.lp_clk_ack),
    .rdi_status (rdi.pl_state_sts),
    .*
  );
  sideband_parallel_if from_remote (
    .clock (clock),
    .reset (reset)
  );

  // Packets on the Lane that aren't for RDI. The remote's RDI packets have
  // priority
  sideband_parallel_if foreign (
    .clock (clock),
    .reset (reset)
  );

  // No packet passes while the sideband is down
  wire is_foreign = foreign.valid === 1 && from_remote.valid !== 1 &&
                    control.sideband_is_down === 0;

  // Injected fault that accepts these packets
  bit takes_foreign;
  initial takes_foreign = is_injected("takes_foreign_packet");
  assign foreign.ready = from_remote.ready | takes_foreign;

  sideband_parallel_if to_remote (
    .clock (clock),
    .reset (reset)
  );
  sideband_parallel_if given (
    .clock (clock),
    .reset (reset)
  );

  // Injected fault that starts one stall in each LinkError and ends it
  // correctly
  bit stalls_in_error, is_stalling, has_stalled;
  wire design_stall_request;
  assign rdi.pl_stallreq = design_stall_request || is_stalling;
  initial stalls_in_error = is_injected("stalls_in_link_error");
  always @(posedge clock) begin
    if (rdi.pl_state_sts !== StatusLinkError) begin
      is_stalling <= 0;
      has_stalled <= 0;
    end else if (is_stalling) is_stalling <= rdi.lp_stallack !== 1;
    else if (stalls_in_error && !has_stalled && !design_stall_request &&
             rdi.lp_stallack === 0) begin
      is_stalling <= 1;
      has_stalled <= 1;
    end
  end

  // Three injected faults. One counts a message as sent when it is given. One
  // counts it only once no message is behind it. The last waits for the final
  // Rsp.Active
  bit counts_when_given, waits_for_empty_queue, waits_for_last_answer;
  logic [2:0] left_before_answer = 0;
  logic [2:0] last_empty = 0;
  logic [2:0] shown_left;
  initial begin
    counts_when_given = is_injected("counts_when_given") ||
                        is_injected("times_from_giving");
    waits_for_empty_queue = is_injected("waits_for_empty_queue");
    waits_for_last_answer = is_injected("waits_for_last_answer");
  end
  always @(posedge clock)
    if (reset) last_empty <= 0;
    else if (control.words_left == control.words_taken)
      last_empty <= control.words_left;
  always @(posedge clock)
    if (reset) left_before_answer <= 0;
    else if (!control.answer_waits) left_before_answer <= control.words_left;
  always_comb begin
    shown_left = control.words_left;
    if (waits_for_last_answer && control.answer_waits)
      shown_left = left_before_answer;
    if (counts_when_given) shown_left = control.words_taken;
    if (waits_for_empty_queue && control.words_left != control.words_taken)
      shown_left = last_empty;
  end

  // While the remote waits for its PM refusal, the PHY may start no other
  // message. One injected fault removes this rule for the block and the
  // training, another only hides it from the training
  logic answer_is_due;
  bit hides_due_answer;
  assign control.holds_training = answer_is_due & !hides_due_answer;
  initial begin
    hides_due_answer = is_injected("trains_before_refusal");
    if (is_injected("talks_before_refusal"))
      force dut.dut._rdiStateMachine_io_pmAnswerOpen = 0;

    // Injected faults that withdraw a message already on offer when the request
    // arrives, or that allow every message
    if (is_injected("offer_taken_back"))
      force dut.dut.isOnOffer = 0;
    if (is_injected("offer_always")) force dut.dut.isOnOffer = 1;
    if (is_injected("requests_late")) ask_late();
  end

  // One injected fault hides from both gates for some clocks that the block
  // requests them to close, when the remote requests LinkError. Another affects
  // only the gate for `pl_trdy`
  localparam int unsigned GATE_DELAY = 8;
  logic block_opens, block_holds, opens_before, holds_before;
  bit asks_gates_late, asks_one_late;
  int unsigned gates_wait = 0;
  initial begin
    asks_gates_late = is_injected("requests_gates_late");
    asks_one_late = is_injected("requests_ready_gate_late");
  end
  always @(posedge clock) begin
    opens_before <= ready_gate;
    holds_before <= receiver_hold;
    if (gates_wait != 0) gates_wait <= gates_wait - 1;
    else if ((asks_gates_late || asks_one_late) && from_remote.valid &&
             from_remote.ready && asks_for_linkerror(from_remote.packet))
      gates_wait <= GATE_DELAY;
  end
  assign ready_gate = gates_wait != 0 ? opens_before : block_opens;
  assign receiver_hold =
      gates_wait != 0 && asks_gates_late ? holds_before : block_holds;

  function automatic bit asks_for_linkerror(logic [127:0] bits);
    return is_message(bits, SidebandMsgLinkMgmtRdiReqLinkError);
  endfunction

  // Injected fault in which a request moves the link to LinkError although it
  // arrives with RDI already in LinkReset or Disabled
  bit follows_late, sees_late;
  initial follows_late = is_injected("follows_late_request");
  always @(posedge clock)
    sees_late <= follows_late && from_remote.valid && from_remote.ready &&
                 rdi.pl_state_sts inside {StatusLinkReset, StatusDisabled} &&
                 is_request(from_remote.packet);

  // Two injected faults for a stray Active request that arrives in PMNAK. One
  // loses the response. With the other the stray response also counts for the
  // next entry, whose own response follows only when RDI is already in Active
  bit loses_answer, counts_stray, owes_answer, had_stray, gives_late;
  logic design_offers;
  logic [127:0] design_packet, late_answer;
  initial begin
    loses_answer = is_injected("loses_answer_to_active");
    counts_stray = is_injected("counts_stray_answer");
  end
  wire is_design_answer = design_offers === 1 &&
      is_message(design_packet, SidebandMsgLinkMgmtRdiRspActive);
  wire is_next_entry = rdi.pl_state_sts inside {StatusReset, StatusRetrain};
  wire takes_away = is_design_answer &&
                    (owes_answer || had_stray && is_next_entry);
  wire shows_late = gives_late && rdi.pl_state_sts === StatusActive;

  // Block counts the lost message as sent and is never informed of the late
  // one
  logic [2:0] hidden_taken = 0, hidden_left = 0, late_word;
  bit late_is_leaving;
  wire has_late_left = late_is_leaving && control.words_left == late_word;
  wire [2:0] block_taken = control.words_taken + hidden_taken;
  wire [2:0] block_left = shown_left + hidden_left - 3'(has_late_left);
  always @(posedge clock)
    if (reset !== 0) begin
      {hidden_taken, hidden_left} <= '0;
      late_is_leaving <= 0;
    end else if (counts_stray) begin
      if (takes_away) begin
        hidden_taken <= hidden_taken + 1;
        hidden_left <= hidden_left + 1;
      end
      if (shows_late && given.ready) begin
        hidden_taken <= hidden_taken - 1;
        late_word <= control.words_taken + 1;
        late_is_leaving <= 1;
      end
      if (has_late_left) begin
        hidden_left <= hidden_left - 1;
        late_is_leaving <= 0;
      end
    end
  assign given.valid = shows_late | design_offers & ~takes_away;
  assign given.packet = shows_late ? late_answer : design_packet;
  always @(posedge clock)
    if (reset !== 0) {owes_answer, had_stray, gives_late} <= '0;
    else begin
      if (takes_away) begin
        owes_answer <= 0;
        had_stray <= 0;
        gives_late <= had_stray;
        late_answer <= design_packet;
      end
      if (shows_late && given.ready) gives_late <= 0;
      if (from_remote.valid && from_remote.ready &&
          rdi.pl_state_sts === StatusActivePmnak &&
          is_message(from_remote.packet, SidebandMsgLinkMgmtRdiReqActive)) begin
        owes_answer <= loses_answer;
        had_stray <= counts_stray;
      end
    end

  // Three injected faults for a response that arrives in Reset after a
  // LinkError has ended our request. With one the block treats it as a request
  // of the remote. With the others it counts as the response to the next
  // request of that kind, either for an exit from Active or for Active
  bit takes_as_request, counts_exit, counts_active;
  initial begin
    takes_as_request = is_injected("takes_old_answer_as_request");
    counts_exit = is_injected("counts_old_answer");
    counts_active = is_injected("counts_old_active");
  end
  sideband_msg_e asked_for = SidebandMsgUndefined;
  sideband_msg_e kept_for = SidebandMsgUndefined;
  bit was_overtaken, gives_kept;
  logic [127:0] kept_answer;
  wire is_old_answer = from_remote.valid === 1 && was_overtaken &&
                       rdi.pl_state_sts === StatusReset &&
                       answers(from_remote.packet, asked_for);
  wire shows_kept = gives_kept && from_remote.valid !== 1;
  wire is_way_out = asked_for inside {
      SidebandMsgLinkMgmtRdiReqRetrain, SidebandMsgLinkMgmtRdiReqLinkReset,
      SidebandMsgLinkMgmtRdiReqDisable};
  wire shows_request = takes_as_request && is_old_answer && is_way_out;
  wire counts_old = is_way_out ? counts_exit :
                    asked_for == SidebandMsgLinkMgmtRdiReqActive && counts_active;
  wire [127:0] block_packet = shows_request ? request_bits(asked_for) :
                              shows_kept ? kept_answer :
                              is_foreign ? foreign.packet : from_remote.packet;
  always @(posedge clock)
    if (reset !== 0) begin
      asked_for <= SidebandMsgUndefined;
      kept_for <= SidebandMsgUndefined;
      {was_overtaken, gives_kept} <= '0;
    end else begin
      if (rdi.pl_state_sts === StatusLinkError &&
          asked_for != SidebandMsgUndefined) was_overtaken <= 1;
      if (from_remote.valid === 1 && answers(from_remote.packet, asked_for))
        asked_for <= SidebandMsgUndefined;
      if (is_old_answer && counts_old) begin
        kept_for <= asked_for;
        kept_answer <= from_remote.packet;
      end
      if (shows_kept) gives_kept <= 0;
      if (given.valid === 1 && given.ready === 1 && is_request(given.packet) &&
          !asks_for_linkerror(given.packet)) begin
        asked_for <= message_of(given.packet);
        was_overtaken <= 0;
        if (message_of(given.packet) == kept_for) begin
          kept_for <= SidebandMsgUndefined;
          gives_kept <= 1;
        end
      end
    end

  function automatic sideband_msg_e message_of(logic [127:0] bits);
    sideband_packet packet = new("packet");
    packet.unpack_bits(bits[63:0], 0);
    return packet.is_stall() ? SidebandMsgUndefined : packet.message;
  endfunction

  function automatic bit answers(logic [127:0] bits,
                                 sideband_msg_e request);
    return request != SidebandMsgUndefined &&
           sideband_message_table::get().answers(message_of(bits), request);
  endfunction

  function automatic logic [127:0] request_bits(sideband_msg_e request);
    sideband_packet packet = new("packet");
    packet.set_message(request);
    return {64'b0, packet.pack_header()};
  endfunction

  function automatic bit is_message(logic [127:0] bits,
                                    sideband_msg_e message);
    sideband_packet packet = new("packet");
    packet.unpack_bits(bits[63:0], 0);
    return packet.message == message;
  endfunction

  // These injected faults hide a cause of LinkError from the block. The PHY
  // forwards `lp_linkerror` over one input only, so no other signal may show it
  bit misses_pin, misses_failure, misses_timeout;
  initial begin
    misses_pin = is_injected("misses_link_error_pin");
    misses_failure = is_injected("misses_phy_failure");
    misses_timeout = is_injected("misses_timeout_in_active");
  end

  // Every switch gets a value in every run, as an unassigned bit has a random
  // initial value
  function automatic bit is_injected(string name);
    return $test$plusargs({"error=", name}) != 0 &&
           $test$plusargs("no_fault") == 0;
  endfunction

  function automatic bit is_request(logic [127:0] bits);
    sideband_packet packet = new("packet");
    packet.unpack_bits(bits[63:0], 0);
    return sideband_message_table::get().is_link_management_request(
        packet.message);
  endfunction

  // Our PHY holds this signal as long as its training is in RESET and RDI isn't
  // in LinkError. Another PHY may send only one pulse when it is ready, so the
  // runs cover both
  bit keeps_reset_up;
  initial begin
    keeps_reset_up = $urandom_range(1) || $test$plusargs("keeps_reset_up");
    `uvm_info("internal_reset", {"internalReset is a ",
                                 keeps_reset_up ? "level" : "pulse"}, UVM_LOW)
  end
  wire resets_as_phy = keeps_reset_up && reset === 0 &&
                       control.ltsm_state ===
                           link_training_model::LtsmStateReset &&
                       rdi.pl_state_sts !== StatusLinkError;

  // Our PHY has no TRAINERROR with an active link on RDI. It requests LinkError
  // there as long as RDI is up, and informs the block with the state itself
  logic was_trainerror = 0;
  wire is_trainerror = control.ltsm_state ===
                           link_training_model::LtsmStateTrainError;
  always @(posedge clock) was_trainerror <= is_trainerror;
  assign control.fails_with_link =
      was_trainerror && is_trainerror && !control.leaves_link_up &&
      rdi.pl_state_sts inside {StatusActive, StatusActivePmnak,
                               StatusRetrain};

  RdiControllerView dut (
    .clk (clock),
    .por (reset & control.reset_pins[0]),
    .dom_rst (reset & control.reset_pins[1]),
    .rdi_lpStateReq (rdi.lp_state_req),
    .rdi_lpWakeReq (rdi.lp_wake_req),
    .rdi_lpClkAck (rdi.lp_clk_ack),
    .rdi_lpStallAck (rdi.lp_stallack),
    .rdi_plWakeAck (rdi.pl_wake_ack),
    .rdi_plClkReq (rdi.pl_clk_req),
    .rdi_plStallReq (design_stall_request),
    .rdi_plStateSts (rdi.pl_state_sts),
    .rdi_plInbandPres (rdi.pl_inband_pres),
    .sbLaneIo_tx_ready (given.ready & ~shows_late | takes_away),
    .sbLaneIo_tx_valid (design_offers),
    .sbLaneIo_tx_bits_data (design_packet),
    .sbTxCount_taken (block_taken),
    .sbTxCount_left (block_left),
    .stallRspReceived (control.stall_told),
    .pmAnswerOpen (answer_is_due),
    .sbLaneIo_rx_ready (from_remote.ready),
    .sbLaneIo_rx_valid (from_remote.valid | is_foreign | shows_kept),
    .sbLaneIo_rx_bits_data (block_packet),
    .ltsmState (control.ltsm_state),
    .sidebandDown (control.sideband_is_down),
    .doRdiBringup (control.is_bringing_up_rdi),
    .trainingTimeout (
        control.training_timeout &
        ~(misses_timeout & rdi.pl_state_sts === StatusActive)),
    .internalLinkError (
        control.link_error_asked & ~misses_failure | sees_late),
    .internalRetrainRequest (control.internal_retrain_request),
    .linkErrorHold (rdi.lp_linkerror & ~misses_pin),
    .internalReset (control.internal_reset | resets_as_phy),
    .cfgSidebandActive (control.config_traffic_waiting),
    .plPhyInRecenter (rdi.pl_phyinrecenter),
    .ungateClocks (control.clocks_ungated),
    .handshakeTimedOut (control.handshake_times_out),
    .cfgClockReady (control.config_may_pass),
    .remoteLinkErrorRequest (control.linkerror_request_seen),
    .remoteOnlyLinkError (control.only_remote_failed),
    .liveLinkTimeout (control.live_timeout),
    .adapterTimeout (control.adapter_timeout),
    .stallDrain (control.drains_adapter),
    .trdyEnable (block_opens),
    .trdyOpen (control.ready_echo),
    .rxHold (block_holds),
    .downMovePending (down_move_pending),
    .txHold (transmitter_hold),
    .rxShut (control.receiver_shut),
    .rxDrop (control.receiver_drops),
    .handshakeTimeout (control.handshake_timeout),
    .linkErrorMin (control.linkerror_minimum)
  );

  assign control.receiver_holds = block_holds;

  // Controller has no data path, so the model of its gate drives this
  // signal
  assign rdi.pl_trdy = control.transmitter_open;

  // Surrounding PHY shows the training until the block shows the link
  assign rdi.pl_phyinrecenter =
      control.is_recentering |
      control.is_bringing_up_rdi & ~rdi.pl_inband_pres;
  assign rdi.pl_valid = 0;
  assign rdi.pl_data = 0;
  assign rdi.pl_retimer_crd = 0;
  assign rdi.pl_error = 0;
  assign rdi.pl_cerror = 0;
  assign rdi.pl_nferror = 0;
  assign rdi.pl_trainerror = 0;
  assign rdi.pl_speedmode = 0;
  assign rdi.pl_max_speedmode = 0;
  assign rdi.pl_lnk_cfg = 0;
  assign rdi.pl_cfg_vld = 0;
  assign rdi.pl_cfg_crd = 0;
  assign rdi.pl_cfg = 0;

  initial begin
    test_common_pkg::set_time_format();
    uvm_config_db #(virtual clock_reset_if)::set(
        null, "uvm_test_top", "clock_reset_vif", clock_reset);
    uvm_config_db #(virtual rdi_if)::set(null, "*.m_rdi_agent*", "vif", rdi);
    uvm_config_db #(virtual phy_control_if)::set(
        null, "*.training", "vif", control);
    uvm_config_db #(virtual phy_control_if)::set(
        null, "*.training_order", "vif", control);
    uvm_config_db #(virtual phy_control_if)::set(
        null, "*.gates", "vif", control);
    uvm_config_db #(virtual phy_control_if)::set(
        null, "*.timeouts", "vif", control);
    uvm_config_db #(virtual phy_control_if)::set(
        null, "*.outcomes", "vif", control);
    uvm_config_db #(virtual phy_control_if)::set(
        null, "*.reports", "vif", control);
    uvm_config_db #(virtual rdi_if)::set(null, "*.reports", "rdi_vif", rdi);
    uvm_config_db #(virtual phy_control_if)::set(
        null, "*.causes", "vif", control);
    uvm_config_db #(virtual rdi_if)::set(null, "*.causes", "rdi_vif", rdi);
    uvm_config_db #(virtual phy_control_if)::set(
        null, "*.queue", "vif", control);
    uvm_config_db #(virtual sideband_parallel_if)::set(
        null, "*.queue", "given_vif", given);
    uvm_config_db #(virtual sideband_parallel_if)::set(
        null, "*.outcomes", "given_vif", given);
    uvm_config_db #(virtual sideband_parallel_if)::set(
        null, "*.timeouts", "given_vif", given);
    uvm_config_db #(virtual sideband_parallel_if)::set(
        null, "*.queue", "to_remote_vif", to_remote);
    uvm_config_db #(virtual sideband_parallel_if)::set(
        null, "*.reports", "from_remote_vif", from_remote);
    uvm_config_db #(virtual sideband_parallel_if)::set(
        null, "*.lane", "vif", foreign);
    uvm_config_db #(virtual sideband_parallel_if)::set(
        null, "*.lane", "from_remote_vif", from_remote);
    uvm_config_db #(virtual phy_control_if)::set(
        null, "*.lane", "control_vif", control);
    uvm_config_db #(virtual sideband_parallel_if)::set(
        null, "*.m_remote_agent*", "from_remote_vif", from_remote);
    uvm_config_db #(virtual sideband_parallel_if)::set(
        null, "*.m_remote_agent*", "to_remote_vif", to_remote);
    run_test();
  end

  // Run for an Adapter that never sends PM requests is invalid if the Adapter
  // sends one
  if_awake: assert property (@(posedge clock)
      $test$plusargs("adapter_never_sleeps") |->
      !(rdi.lp_state_req === RequestL1 || rdi.lp_state_req === RequestL2))
    else `uvm_error("variant", "expected no request for L1 or L2, actual one")

  // Our request appears some clocks after the block could have sent it
  localparam int unsigned LATE_CLOCKS = 20;

  task automatic ask_late();
    int unsigned waited = 0;
    forever begin
      @(posedge clock);
      if (!rdi.lp_stallack || ready_gate) waited = 0;
      else if (!control.ready_echo) waited++;
      if (rdi.lp_stallack && waited < LATE_CLOCKS)
        force dut.dut.rdiStateMachine.requester.io_mayExitActive = 0;
      else release dut.dut.rdiStateMachine.requester.io_mayExitActive;
    end
  endtask
endmodule
