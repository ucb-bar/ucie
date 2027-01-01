// Remote sends a request as soon as it has sent and received {SBINIT Out of
// Reset}, because "Any sideband message exchange can now be performed". The
// request is for an RDI state or a register, before or after {SBINIT done req}.
// Without a response the remote's RDI enters LinkError at the timeout, and the
// next training has to bring the link up as usual
class remote_asks_early_test extends link_up_test;
  localparam int unsigned SHORT_TIMEOUT = 24000;
  localparam int unsigned KINDS = 4;

  // Far longer than both sides need to reach RESET after a link has ended
  localparam realtime LONGEST_END = 200us;

  // Duration of each calibration, of which MBTRAIN has several
  localparam int unsigned SLOW_NS = 8000;

  localparam int unsigned WRITES_IN_A_ROW = 3;
  localparam int unsigned RETRIES = 3;
  localparam int unsigned STARTERS = 3;
  typedef enum int {TrainingTriggerAdapter, TrainingTriggerSoftware,
      TrainingTriggerRemote} training_trigger_e;

  typedef enum int {EarlyRemoteReqLinkReset, EarlyRemoteReqDisabled, EarlyRemoteReqRead,
      EarlyRemoteReqWrite} early_remote_req_e;

  local exit_watch watch;
  local early_answer_watch answers;
  local int unsigned requests_not_sent;
  local bit is_over;
  local bit is_up;

  `uvm_component_utils(remote_asks_early_test)

  covergroup early with function sample(early_remote_req_e kind, bit is_after_request,
                                        bit is_answered, bit has_recovered);
    option.per_instance = 1;
    option.comment = "RDI and register requests of the remote in SBINIT";
    asked: coverpoint kind;
    place: coverpoint is_after_request;
    all: cross asked, place;
    recovered: coverpoint has_recovered {bins yes = {1};}
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    early = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.state_timeout = SHORT_TIMEOUT;
    cfg.may_fail_trainings = 1;
    cfg.post_randomize();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    watch = exit_watch::type_id::create("watch", this);
    answers = early_answer_watch::type_id::create("answers", this);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.adapter.event_port.connect(watch.event_imp);
    env.sideband.packet_port.connect(watch.packet_imp);
    env.sideband.packet_port.connect(answers.analysis_export);
  endfunction

  virtual task run_stimulus();
    super.run_stimulus();
    for (int unsigned i = 0; i < 2 * KINDS; i++)
      send_early_request(early_remote_req_e'(i / 2), i[0], $urandom_range(1));

    // With these calibrations the time limit is reached in the middle of
    // MBTRAIN
    cfg.remote.calibration_delay.set_range(SLOW_NS, SLOW_NS);
    for (int unsigned i = 0; i < 2 * KINDS; i++)
      send_early_request(early_remote_req_e'(i / 2), i[0], $urandom_range(1));
    cfg.remote.calibration_delay.set_range(0, 0);
    for (int unsigned i = 0; i < STARTERS; i++)
      write_in_a_row(training_trigger_e'(i), $urandom_range(1) * RETRIES);
    `uvm_info("link_error_not_sent", $sformatf(
        {"%0d requests for LinkError left out, as the remote was in RESET ",
         "before its turn came"}, requests_not_sent), UVM_LOW)
  endtask

  // Remote writes in each training, so none completes until it stops
  local task write_in_a_row(training_trigger_e starter, int unsigned retries);
    bit [4:0] tag;
    end_link();
    control_vif.retry_amount = retries;
    cfg.remote.starts_training = starter == TrainingTriggerRemote;
    is_over = 0;
    is_up = 0;
    if (starter == TrainingTriggerAdapter) fork
      begin
        bring_up_link();
        is_up = 1;
      end
    join_none
    for (int unsigned i = 0; i < WRITES_IN_A_ROW; i++) begin
      int unsigned errors_before = env.training_retries.escalations;
      realtime started_at;
      remote_message_port::early_write_data_e look = $urandom_range(1) ?
          remote_message_port::EarlyWriteDataHeaderAppearsInvalid :
          remote_message_port::EarlyWriteDataDataAppearsInvalid;
      env.remote.messages.plan_early_access(1, $urandom_range(1), tag, look);
      answers.expect_completion(tag);
      if (starter != TrainingTriggerAdapter) leave_to_reset();
      if (starter == TrainingTriggerSoftware) start_training();
      wait (control_vif.link_state === 1);
      started_at = $realtime;
      wait (control_vif.link_state !== 1);
      #20ns;
      `uvm_info("early_message", $sformatf(
          {"%s, %0d retries, write %0d, %s: ended %0t into SBINIT, state %0d, ",
           "RDI %0h, parity 0b%0b, route 0b%0b, untaken 0b%0b, fatal error 0b%0b, ",
           "fatal events %0d"}, starter.name(), retries, i, look.name(),
          $realtime - 20ns - started_at, control_vif.link_state,
          rdi_vif.pl_state_sts, control_vif.had_parity_error,
          control_vif.has_invalid_route_below, control_vif.has_unread_message,
          control_vif.has_fatal_error, answers.fatal_events), UVM_LOW)
      if (control_vif.link_state !== 7)
        `uvm_error("early_write_ends", "expected TRAINERROR")
      wait (env.remote.status.state == StateReset);
    end
    if (starter != TrainingTriggerAdapter) begin
      leave_to_reset();
      if (starter == TrainingTriggerSoftware) start_training();
      bring_up_link();
    end else wait (is_up);
    exchange_data();
    env.adapter_messages.bus.sequencer.release_all();
    control_vif.retry_amount = 0;
    cfg.remote.starts_training = 1;
    `uvm_info("early_message", $sformatf(
        "%s, %0d retries, link up again after the writes, RDI %0h",
        starter.name(), retries, rdi_vif.pl_state_sts), UVM_LOW)
  endtask

  local task send_early_request(early_remote_req_e kind, bit is_after_request,
                       bit asks_for_active);
    int unsigned fatal_before;
    string place;
    bit [4:0] tag;
    is_over = 0;
    is_up = 0;
    end_link();
    leave_to_reset();
    case (kind)
      EarlyRemoteReqLinkReset: begin
        env.remote.messages.plan_early_message(SidebandMsgLinkMgmtRdiReqLinkReset,
                                               is_after_request);
        answers.expect_message(SidebandMsgLinkMgmtRdiRspLinkReset);
      end
      EarlyRemoteReqDisabled: begin
        env.remote.messages.plan_early_message(SidebandMsgLinkMgmtRdiReqDisable,
                                               is_after_request);
        answers.expect_message(SidebandMsgLinkMgmtRdiRspDisable);
      end
      default: begin
        env.remote.messages.plan_early_access(kind == EarlyRemoteReqWrite,
                                              is_after_request, tag);
        answers.expect_completion(tag);
      end
    endcase
    watch.start_over();

    // Remote's RDI is in transition to the requested state
    if (kind inside {EarlyRemoteReqLinkReset, EarlyRemoteReqDisabled}) begin
      env.remote.rdi.holds_active_request = 1;
      env.remote.rdi.holds_answers = 1;
    end
    start_training();
    fork
      begin
        if (!asks_for_active) wait (is_over);
        bring_up_link();
        is_up = 1;
      end
    join_none
    wait (env.remote.messages.has_sent_early);
    place = is_after_request ? "after done req" : "before done req";
    `uvm_info("early_message", $sformatf(
        "%s %s, requests Active 0b%0b, remote in %s, the design's state %0d",
        kind.name(), place, asks_for_active, env.remote.status.state.name(),
        control_vif.link_state), UVM_LOW)
    #1us;
    `uvm_info("early_message", $sformatf(
        "1 us later, response 0b%0b, fatal events %0d, unconsumed 0b%0b, RDI %0h, %s",
        answers.is_answered, answers.fatal_events, control_vif.has_unread_message,
        rdi_vif.pl_state_sts, state_text()), UVM_LOW)
    wait_for_the_end(kind);
    `uvm_info("early_message", $sformatf(
        "at the limit, response 0b%0b, fatal events %0d, RDI %0h, %s",
        answers.is_answered, answers.fatal_events, rdi_vif.pl_state_sts,
        state_text()), UVM_LOW)
    if (!answers.is_answered && env.remote.status.state != StateReset)
      abandon_handshake();
    release_active_request(answers.is_answered);
    env.remote.rdi.holds_answers = 0;
    judge_end(kind, place);
    is_over = 1;
    wait (is_up);
    exchange_data();
    early.sample(kind, is_after_request, answers.is_answered, 1);
    `uvm_info("early_message", $sformatf("%s %s: the link is up again, RDI %0h",
        kind.name(), place, rdi_vif.pl_state_sts), UVM_LOW)
  endtask

  // Held request belongs to a link that has ended, so RESET drops it
  local task release_active_request(bit is_answered);
    fork
      begin
        if (!is_answered) wait (env.remote.status.state == StateReset);
        env.remote.rdi.holds_active_request = 0;
      end
    join_none
  endtask

  local function string state_text();
    return $sformatf("remote in %s, the design's state %0d",
                     env.remote.status.state.name(), control_vif.link_state);
  endfunction

  local task wait_for_the_end(early_remote_req_e kind);
    fork
      begin
        fork
          wait (answers.is_answered);
          wait (env.remote.status.state == StateReset);
          #(cfg.state_timeout * logical_phy_config::CLOCK_PERIOD);
        join_any
        disable fork;
      end
    join
  endtask

  // "RDI transitions to LinkError", which the remote reports to the design
  local task abandon_handshake();
    fork
      begin
        fork
          wait (env.remote.status.state != StateLinkInit);
          #(cfg.state_timeout * logical_phy_config::CLOCK_PERIOD);
        join_any
        disable fork;
      end
    join
    if (env.remote.status.state == StateReset) return;
    if (env.remote.status.state == StateActive)
      env.remote.request_state(SidebandMsgLinkMgmtRdiReqLinkError);
    else begin
      wait_for_turn();

      // Remote's Transmitters are held low by then
      if (env.remote.status.state == StateReset) begin
        requests_not_sent++;
        return;
      end

      // Remote may enter LINKINIT meanwhile, and only one request may be open
      env.remote.rdi.holds_active_request = 1;
      env.remote.messages.send(SidebandMsgLinkMgmtRdiReqLinkError);
      -> env.remote.messages.spoiler.abandons_training;
    end
  endtask

  // Remote's request for Active is of the same kind, and only one of them
  // may be pending until it has a response or its time limit has passed
  local task wait_for_turn();
    realtime recalibration_end_time = answers.active_request_time +
        cfg.state_timeout * logical_phy_config::CLOCK_PERIOD;
    if (!answers.is_active_open || $realtime >= recalibration_end_time) return;
    `uvm_info("waits_for_sideband_grant", $sformatf(
        "%0t left for the remote's request for Active, %s",
        recalibration_end_time - $realtime, state_text()), UVM_LOW)
    fork
      begin
        fork
          wait (!answers.is_active_open);
          #(recalibration_end_time - $realtime);
        join_any
        disable fork;
      end
    join
  endtask

  // With RDI in LinkError the LTSM stays in TRAINERROR until the local Adapter
  // sends a request
  local function bit has_ended();
    return control_vif.link_state === 0 ||
           control_vif.link_state === 7 &&
           rdi_vif.pl_state_sts === StatusLinkError;
  endfunction

  // Completed register access has no effect on the link
  local task judge_end(early_remote_req_e kind, string place);
    if (answers.is_answered && kind inside {EarlyRemoteReqRead, EarlyRemoteReqWrite}) return;
    fork
      begin
        fork
          while (!has_ended()) @(control_vif.cb);
          #LONGEST_END;
        join_any
        disable fork;
      end
    join
    if (!has_ended())
      `uvm_error("early_link_ends", $sformatf(
          "expected the design down, actual %s", state_text()))
    `uvm_info("early_message", $sformatf("ended: RDI %0h, %s",
        rdi_vif.pl_state_sts, state_text()), UVM_LOW)
  endtask
endclass
