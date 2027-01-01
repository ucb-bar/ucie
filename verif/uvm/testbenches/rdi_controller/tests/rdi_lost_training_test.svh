// Link is lost during the training or the bring-up, within a few clocks of
// a request or response of one of the dies. RDI also gets a second cause for
// LinkError just when the first one ends
class rdi_lost_training_test extends rdi_controller_test;
  localparam int unsigned ROUNDS = 120;

  // From our last message to the remote's response, including the delay of its
  // driver. The response to a request that LinkError has overtaken arrives
  // during LinkError
  localparam int unsigned ANSWER_CLOCKS = 250;
  localparam int unsigned RESIDENCY_EXTRA = 100;
  localparam int unsigned SAME_MOMENT = 6;
  localparam int unsigned REST_MOST = 60;
  localparam int unsigned STEP_MOST = 12;
  localparam int unsigned REQUEST_MOST = 3;
  localparam int unsigned LEAD_MOST = 12;

  // Rounds in which the response targets the clock of our timeout
  localparam int unsigned AIMED_ROUNDS = 12;
  localparam int unsigned AIM_MOST = 2;

  // Set until the next training
  local bit remote_has_failed;

  `uvm_component_utils(rdi_lost_training_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);

    // Remote sends requests in place of responses
    remote_cfg.remote_may_be_late = 1;
    remote_cfg.response_delay.set_range(0, SAME_MOMENT);
    adapter_cfg.request_delay.set_range(0, REQUEST_MOST);
    if ($urandom_range(1))
      adapter_cfg.acknowledge_delay.set_range(0, REQUEST_MOST);
  endfunction

  protected virtual function void choose_timers();
    super.choose_timers();
    adapter_cfg.linkerror_residency = queue_cfg.longest_wait() + ANSWER_CLOCKS +
                                      $urandom_range(RESIDENCY_EXTRA);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);

    // LinkError ends the earlier requests
    env.refusals.has_late_answers = 1;
    env.training.has_own_events = 0;
    env.training.is_loss_hidden = 1;
    env.training.step_delay.set_range(1, STEP_MOST);
    env.training.trainerror_delay.set_range(1, STEP_MOST);
  endfunction

  virtual task run_stimulus();
    fork
      remote.start(env.m_remote_agent.sequencer);
      watch_for_failure();
    join_none
    situation_log::expect_one("failure_in_training");
    situation_log::expect_one("lost_in_bring_up");
    situation_log::expect_one("second_failure");
    situation_log::expect_one("second_failure_of_remote");
    situation_log::expect_one("remote_fails_as_sideband_returns");
    situation_log::expect_one("request_in_train_error");
    situation_log::expect_one("answer_held_back");
    situation_log::expect_one("answer_at_the_timeout");
    situation_log::expect_one("failure_as_software_clears");
    repeat (ROUNDS) begin
      ask_for_a_link();
      randcase
        3: fail_in_training();
        3: lose_bring_up();
        4: fail_twice();
        1: ask_in_trainerror();
        1: hold_answer_back();
        2: fail_as_software_clears();
        2: fail_as_sideband_returns();
      endcase
    end
    env.training.failed_trainings_percent = 0;
    repeat (AIMED_ROUNDS) begin
      ask_for_a_link();
      answer_at_timeout();
    end
    if (env.timeouts.answers_at_timeout == 0)
      `uvm_error("no_answer_at_the_timeout",
                 "expected a response in the clock of a timeout, actual none")
    ask_for_a_link();
    env.m_rdi_agent.link.wait_for_status(StatusActive);
    #DRAIN_TIME;
  endtask

  // Starts from any RDI state that the last round has left. A link that came up
  // anyway fails now
  local task ask_for_a_link();
    fork
      ask_adapter_for(RequestActive);
    join_none
    fork begin
      fork
        env.training.wait_for_training();
        forever begin
          env.m_rdi_agent.link.wait_for_status(StatusActive);
          env.training.report_failure();
          env.m_rdi_agent.link.wait_for_status(StatusLinkError);
        end
      join_any
      disable fork;
    end join
    remote_has_failed = 0;
  endtask

  // Both dies send requests, and one of them fails
  local task fail_in_training();
    wait_a_while(REST_MOST);
    fork
      begin
        wait_a_while();
        if ($urandom_range(1)) ask_adapter_for(pick_exit());
      end
      begin
        wait_a_while();
        send_request(pick_remote_exit());
        wait_a_while();
        if ($urandom_range(1)) send_request(pick_remote_exit());
      end
      begin
        wait_a_while(3 * SAME_MOMENT);
        fail();
      end
    join
    if (env.m_rdi_agent.link.status == StatusLinkError)
      situation_log::note("failure_in_training");
  endtask

  // First responses of the Active handshake have arrived
  local task lose_bring_up();
    env.training.wait_for_bring_up();
    if ($urandom_range(1)) remote.rdi.wait_for_first_answer();
    fork
      begin
        wait_a_while();
        ask_adapter_for(pick_exit());
      end
      begin
        wait_a_while();
        send_request(pick_remote_exit());
      end
      begin
        wait_a_while();
        if ($urandom_range(1)) env.training.lose_bring_up_now();
        else fail();
      end
    join
    if (env.m_rdi_agent.link.status != StatusActive)
      situation_log::note("lost_in_bring_up");
  endtask

  // Second cause occurs at about the time when RDI may leave LinkError.
  // Once the PHY has left TRAINERROR, a cause from the remote would already
  // belong to the next link
  local task fail_twice();
    virtual phy_control_if phy_control_vif = env.training.phy_control_vif;
    realtime over_at;
    fail();
    env.m_rdi_agent.link.wait_for_status(StatusLinkError);
    over_at = $realtime + adapter_cfg.linkerror_residency * CLOCK_PERIOD;
    fork
      ask_adapter_for(RequestActive);
    join_none
    env.training.wait_for_trainerror();
    if (!remote_has_failed && $urandom_range(1)) begin
      wait_until(over_at, LEAD_MOST);
      if (phy_control_vif.ltsm_state != link_training_model::LtsmStateTrainError) return;
      send_request(SidebandMsgLinkMgmtRdiReqLinkError, 1);
      situation_log::note("second_failure_of_remote");
    end else begin
      // Pin follows one clock later and may stay high beyond that time
      wait_until(over_at + 2 * CLOCK_PERIOD, SAME_MOMENT);
      repeat ($urandom_range(SAME_MOMENT, 1)) env.training.report_failure();
    end
    situation_log::note("second_failure");
  endtask

  // Sideband of the next link has just been initialized, and its first
  // message is another LinkError request of the remote
  local task fail_as_sideband_returns();
    virtual phy_control_if phy_control_vif = env.training.phy_control_vif;
    prompt_message_sequence failure =
        prompt_message_sequence::type_id::create("failure");
    env.training.report_failure();
    env.m_rdi_agent.link.wait_for_status(StatusLinkError);
    fork
      ask_adapter_for(RequestActive);
    join_none
    wait (phy_control_vif.ltsm_state == link_training_model::LtsmStateSbInit);
    wait (phy_control_vif.ltsm_state != link_training_model::LtsmStateSbInit);
    if (phy_control_vif.ltsm_state != link_training_model::LtsmStateMbInit) return;
    uvm_wait_for_nba_region();
    if (is_waiting()) return;
    env.m_remote_agent.sequencer.reserve_link_request(SidebandMsgLinkMgmtRdiReqLinkError);
    remote_has_failed = 1;
    failure.message = SidebandMsgLinkMgmtRdiReqLinkError;
    failure.start(env.m_remote_agent.sequencer);
    situation_log::note("remote_fails_as_sideband_returns");
  endtask

  // Only the remote has failed, so software may end the LinkError after the
  // minimum time. This PHY fails in the same clock. The Adapter makes no
  // request, as RDI would follow it earlier
  local task fail_as_software_clears();
    virtual phy_control_if phy_control_vif = env.training.phy_control_vif;
    realtime over_at;
    send_request(SidebandMsgLinkMgmtRdiReqLinkError);
    if (!remote_has_failed) return;
    env.m_rdi_agent.link.wait_for_status(StatusLinkError);
    over_at = $realtime + adapter_cfg.linkerror_residency * CLOCK_PERIOD;
    ask_adapter_for(RequestNop);
    env.training.wait_for_trainerror();
    wait_until(over_at + SAME_MOMENT * CLOCK_PERIOD, SAME_MOMENT);
    if (phy_control_vif.ltsm_state != link_training_model::LtsmStateTrainError ||
        phy_control_vif.only_remote_failed !== 1) return;
    @(phy_control_vif.driver_cb);
    phy_control_vif.driver_cb.internal_reset <= 1;
    env.training.report_failure();
    phy_control_vif.driver_cb.internal_reset <= 0;
    @(phy_control_vif.driver_cb);
    situation_log::note("failure_as_software_clears");
  endtask

  // Our response can't be sent for so long that the remote reaches its time
  // limit, while this PHY also fails
  local task hold_answer_back();
    sideband_msg_e asked = $urandom_range(1) ? SidebandMsgLinkMgmtRdiReqLinkReset
                                                 : SidebandMsgLinkMgmtRdiReqDisable;
    if (remote_has_failed || is_waiting()) return;
    partner.is_left_to_test = 1;
    env.queue.set_frozen(1);
    send_request(asked);
    #(remote_cfg.request_timeout + REST_MOST * CLOCK_PERIOD);
    fork
      begin
        wait_a_while();
        env.training.report_failure();
      end
      begin
        wait_a_while();
        env.m_remote_agent.sequencer.release_link_request(asked);
        send_request(SidebandMsgLinkMgmtRdiReqLinkError, 1);
      end
    join
    #(REST_MOST * CLOCK_PERIOD);
    env.queue.set_frozen(0);
    partner.is_left_to_test = 0;
    situation_log::note("answer_held_back");
  endtask

  // Remote's response arrives in the clock of our timeout, or just before
  // it
  local task answer_at_timeout();
    prompt_message_sequence answer =
        prompt_message_sequence::type_id::create("answer");
    realtime over_at;
    bit is_for_disabled = $urandom_range(1);
    env.m_rdi_agent.link.wait_for_status(StatusActive);
    partner.hold_answers();
    fork
      ask_adapter_for(is_for_disabled ? RequestDisabled : RequestLinkReset);
    join_none
    partner.wait_for_request(is_for_disabled ? SidebandMsgLinkMgmtRdiReqDisable
                                             : SidebandMsgLinkMgmtRdiReqLinkReset);

    // Message is on the pins one clock before the block receives it
    over_at = $realtime + handshake_timeout * CLOCK_PERIOD;
    wait_until(over_at, AIM_MOST);
    partner.forget_requests();
    answer.message = is_for_disabled ? SidebandMsgLinkMgmtRdiRspDisable
                                     : SidebandMsgLinkMgmtRdiRspLinkReset;
    answer.start(env.m_remote_agent.sequencer);
    #(REST_MOST * CLOCK_PERIOD);
  endtask

  // Training is lost, mostly without LinkError. The remote still sends a
  // request, and RESET may stop the sideband before our response to it
  local task ask_in_trainerror();
    virtual phy_control_if phy_control_vif = env.training.phy_control_vif;
    env.training.failed_trainings_percent = 100;
    wait (phy_control_vif.ltsm_state == link_training_model::LtsmStateTrainError);
    env.training.failed_trainings_percent = 0;
    wait_a_while(2 * STEP_MOST);
    if (phy_control_vif.ltsm_state != link_training_model::LtsmStateTrainError) return;
    send_request(pick_remote_exit(), 1);
    situation_log::note("request_in_train_error");
  endtask

  local task fail();
    layer_link_error_sequence failure =
        layer_link_error_sequence::type_id::create("failure");
    randcase
      2: env.training.report_failure();
      1: failure.start(env.m_rdi_agent.sequencer);
      1: begin
        send_request(SidebandMsgLinkMgmtRdiReqLinkError);

        // Remote may have had no opportunity to send its request
        if (!remote_has_failed) env.training.report_failure();
      end
    endcase
  endtask

  local function state_request_e pick_exit();
    return $urandom_range(1) ? RequestLinkReset : RequestDisabled;
  endfunction

  local function sideband_msg_e pick_remote_exit();
    randcase
      1: return SidebandMsgLinkMgmtRdiReqLinkReset;
      1: return SidebandMsgLinkMgmtRdiReqDisable;
      1: return SidebandMsgLinkMgmtRdiReqLinkError;
    endcase
  endfunction

  // Remote has only one request open at a time, and sends none after either
  // die has reported a LinkError
  local task send_request(sideband_msg_e message, bit is_late = 0);
    sideband_message_sequence request =
        sideband_message_sequence::type_id::create("request");
    int unsigned session;
    if (!is_late && !env.training.is_sideband_up()) return;
    if (remote_has_failed || is_waiting()) return;
    if (message == SidebandMsgLinkMgmtRdiReqLinkError) remote_has_failed = 1;
    request.message = message;
    request.waits_for_response = 0;
    session = env.m_remote_agent.sequencer.link_session;
    request.start(env.m_remote_agent.sequencer);

    // Link was lost before the request could be sent, so the design never
    // received it
    if (message == SidebandMsgLinkMgmtRdiReqLinkError &&
        env.m_remote_agent.sequencer.link_session != session) remote_has_failed = 0;
  endtask

  local function bit is_waiting();
    sideband_msg_e requests[$] = '{
        SidebandMsgLinkMgmtRdiReqActive, SidebandMsgLinkMgmtRdiReqRetrain,
        SidebandMsgLinkMgmtRdiReqLinkReset, SidebandMsgLinkMgmtRdiReqDisable,
        SidebandMsgLinkMgmtRdiReqLinkError};
    foreach (requests[i])
      if (env.m_remote_agent.sequencer.has_open_link_request(requests[i])) return 1;
    return 0;
  endfunction

  // LinkError of this die informs the remote as soon as the message arrives
  local task watch_for_failure();
    mailbox #(sideband_packet) heard = env.m_remote_agent.sequencer.listen();
    sideband_packet packet;
    forever begin
      heard.get(packet);
      if (packet.message == SidebandMsgLinkMgmtRdiReqLinkError) remote_has_failed = 1;
    end
  endtask

  // Ends slightly before that time, as the next steps take a few clocks
  local task wait_until(realtime moment, int unsigned most);
    realtime start = moment - $urandom_range(most) * CLOCK_PERIOD;
    if (start > $realtime) #(start - $realtime);
  endtask

  local task wait_a_while(int unsigned longest = SAME_MOMENT);
    repeat ($urandom_range(longest)) @(posedge clock_reset_vif.clock);
  endtask
endclass
