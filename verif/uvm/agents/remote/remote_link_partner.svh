// Remote's link training. One state runs at a time, in parallel with the
// check of its time limit and with the detection of the design's request to end
// the training
class remote_link_partner extends uvm_component;
  remote_choices choices;
  remote_link_status status;
  remote_message_port messages;
  remote_power power;
  remote_transmitter transmitter;
  remote_receiver receiver;
  remote_data_source data_source;
  data_lane_monitor data_monitor;
  uvm_sequencer_base sequencer;
  remote_rdi_partner rdi;
  sideband_adapter_partner adapter;
  remote_recalibration recalibration;

  // Time limits from the timer registers of the testbench. The remote's own
  // limit may be longer than the design's
  realtime residency_limit;
  realtime local_residency_limit;
  realtime residency_minimum;

  uvm_analysis_port #(training_state_e) state_port;

  // Publishes each fault that the remote injects
  uvm_analysis_port #(message_spoiler) fault_port;

  // Names for the constructor arguments of the training steps
  localparam bit TRANSMITTER_TESTS = 1;
  localparam bit RECEIVER_TESTS = 0;
  localparam bit TRAINS_VALID = 1;
  localparam bit TRAINS_DATA = 0;

  local remote_state states[training_state_e];

  // Number of transitions from SBINIT to TRAINERROR with a message pending
  int unsigned ends_after_messages;
  int unsigned ends_before_messages;

  `uvm_component_utils(remote_link_partner)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    state_port = new("state_port", this);
    fault_port = new("fault_port", this);
    status = remote_link_status::type_id::create("status");
    messages = remote_message_port::type_id::create("messages");
    recalibration = remote_recalibration::type_id::create("recalibration");
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    power = remote_power::type_id::create("power", this);
    messages.power = power;
    messages.choices = choices;
    transmitter = remote_transmitter::type_id::create("transmitter", this);
    receiver = remote_receiver::type_id::create("receiver", this);
    data_source = remote_data_source::type_id::create("data_source", this);
    data_monitor = data_lane_monitor::type_id::create("data_monitor", this);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    transmitter.choices = choices;
    transmitter.status = status;
    receiver.status = status;
    data_source.choices = choices;
    data_source.status = status;
    data_source.transmitter = transmitter;
    data_source.adapter = adapter;
    data_source.rdi = rdi;
    rdi.spoiler = messages.spoiler;
    rdi.status = status;
  endfunction

  virtual function void start_of_simulation_phase(uvm_phase phase);
    super.start_of_simulation_phase(phase);
    recalibration.messages = messages;
    recalibration.transmitter = transmitter;
    recalibration.receiver = receiver;
    recalibration.choices = choices;
    recalibration.status = status;
    add_states();
    set_time_limits(residency_limit, residency_minimum);
  endfunction

  // Design's time limit and the remote's own, longer one. The residency in
  // RESET applies only to the remote
  function void set_time_limits(realtime limit, realtime reset_minimum);
    remote_sbinit_state sbinit;
    remote_reset_state reset;
    residency_limit = limit;
    residency_minimum = reset_minimum;
    local_residency_limit = limit *
        (PERCENT + choices.extra_residency_percent) / PERCENT;
    messages.residency_limit = limit;
    rdi.residency_limit = limit;
    foreach (states[identity])
      states[identity].residency_limit = local_residency_limit;
    if (states.exists(StateSbInit) && $cast(sbinit, states[StateSbInit]))
      sbinit.remote_residency_limit = limit;
    if (states.exists(StateReset) && $cast(reset, states[StateReset]))
      reset.residency_minimum = reset_minimum;
  endfunction

  protected virtual function void add_states();
    remote_reset_state reset =
        remote_reset_state::type_id::create("reset");
    remote_sbinit_state sbinit =
        remote_sbinit_state::type_id::create("sbinit");
    reset.residency_minimum = residency_minimum;
    add_state(StateReset, reset);
    add_state(StateSbInit, sbinit);
    add_state(StateMbInitParam, remote_param_state::type_id::create("param"));
    add_done_state(StateMbInitCal, SidebandMsgMbInitCalDoneReq, StateMbInitRepairClk);
    add_state(StateMbInitRepairClk,
              remote_repairclk_state::type_id::create("repairclk"));
    add_state(StateMbInitRepairVal,
              remote_repairval_state::type_id::create("repairval"));
    add_state(StateMbInitReversalMb,
              remote_reversalmb_state::type_id::create("reversalmb"));
    add_state(StateMbInitRepairMb,
              remote_repairmb_state::type_id::create("repairmb"));
    add_training_states();
    add_link_states();
  endfunction

  local function void add_training_states();
    add_test_state(StateMbTrainValVref, SidebandMsgMbTrainValVrefStartReq,
                   SidebandMsgMbTrainValVrefEndReq, RECEIVER_TESTS, TRAINS_VALID,
                   StateMbTrainDataVref);
    add_test_state(StateMbTrainDataVref, SidebandMsgMbTrainDataVrefStartReq,
                   SidebandMsgMbTrainDataVrefEndReq, RECEIVER_TESTS, TRAINS_DATA,
                   StateMbTrainSpeedIdle);
    add_state(StateMbTrainSpeedIdle,
              remote_speedidle_state::type_id::create("speedidle"));
    add_done_state(StateMbTrainTxSelfCal, SidebandMsgMbTrainTxSelfCalDoneReq,
                   StateMbTrainRxClkCal);
    add_state(StateMbTrainRxClkCal,
              remote_rxclkcal_state::type_id::create("rxclkcal"));
    add_test_state(StateMbTrainValTrainCenter, SidebandMsgMbTrainValTrainCenterStartReq,
                   SidebandMsgMbTrainValTrainCenterDoneReq, TRANSMITTER_TESTS,
                   TRAINS_VALID, StateMbTrainValTrainVref);
    add_test_state(StateMbTrainValTrainVref, SidebandMsgMbTrainValTrainVrefStartReq,
                   SidebandMsgMbTrainValTrainVrefDoneReq, RECEIVER_TESTS, TRAINS_VALID,
                   StateMbTrainDataTrainCenter1);
    add_test_state(StateMbTrainDataTrainCenter1, SidebandMsgMbTrainDataTrainCenter1StartReq,
                   SidebandMsgMbTrainDataTrainCenter1EndReq, TRANSMITTER_TESTS,
                   TRAINS_DATA, StateMbTrainDataTrainVref);
    add_test_state(StateMbTrainDataTrainVref, SidebandMsgMbTrainDataTrainVrefStartReq,
                   SidebandMsgMbTrainDataTrainVrefEndReq, RECEIVER_TESTS, TRAINS_DATA,
                   StateMbTrainRxDeskew);
    add_test_state(StateMbTrainRxDeskew, SidebandMsgMbTrainRxDeskewStartReq,
                   SidebandMsgMbTrainRxDeskewEndReq, RECEIVER_TESTS, TRAINS_DATA,
                   StateMbTrainDataTrainCenter2);
    add_test_state(StateMbTrainDataTrainCenter2, SidebandMsgMbTrainDataTrainCenter2StartReq,
                   SidebandMsgMbTrainDataTrainCenter2EndReq, TRANSMITTER_TESTS,
                   TRAINS_DATA, StateMbTrainLinkSpeed);
    add_state(StateMbTrainLinkSpeed,
              remote_linkspeed_state::type_id::create("linkspeed"));
    add_state(StateMbTrainRepair, remote_repair_state::type_id::create("repair"));
  endfunction

  local function void add_link_states();
    remote_linkinit_state linkinit =
        remote_linkinit_state::type_id::create("linkinit");
    remote_active_state active = remote_active_state::type_id::create("active");
    remote_phyretrain_state retrain =
        remote_phyretrain_state::type_id::create("retrain");
    retrain.data_monitor = data_monitor;
    linkinit.rdi = rdi;
    linkinit.data_monitor = data_monitor;
    active.rdi = rdi;
    active.adapter = adapter;
    active.recalibration = recalibration;
    add_state(StateLinkInit, linkinit);
    add_state(StateActive, active);
    add_state(StatePhyRetrain, retrain);
  endfunction

  // While the hold is set, no trigger starts a training
  function void hold_in_reset(bit is_held);
    remote_reset_state reset;
    if (!$cast(reset, states[StateReset]))
      `uvm_fatal("states_visited", "the remote has another state for RESET")
    reset.is_held = is_held;
  endfunction

  // Remote's own request for Retrain, sent once its data is transmitted
  task request_retrain();
    rdi.stop_data();
    transmitter.wait_until_parked();
    rdi.request_retrain();
  endtask

  // The same for the other states that an Adapter can request
  task request_state(sideband_msg_e message);
    rdi.stop_data();
    transmitter.wait_until_parked();
    rdi.request_state(message);
  endtask

  protected function void add_state(training_state_e identity,
                                    remote_state state);
    state.messages = messages;
    state.transmitter = transmitter;
    state.receiver = receiver;
    state.choices = choices;
    state.status = status;
    state.residency_limit = local_residency_limit;
    states[identity] = state;
  endfunction

  protected function void add_test_state(
      training_state_e identity, sideband_msg_e start_request,
      sideband_msg_e end_request, bit tests_transmitter, bit trains_valid,
      training_state_e next);
    remote_test_state state = remote_test_state::type_id::create("state");
    state.start_request = start_request;
    state.end_request = end_request;
    state.tests_transmitter = tests_transmitter;
    state.trains_valid = trains_valid;
    state.next = next;
    add_state(identity, state);
  endfunction

  protected function void add_done_state(training_state_e identity,
                                         sideband_msg_e done_request,
                                         training_state_e next);
    remote_done_state state = remote_done_state::type_id::create("state");
    state.done_request = done_request;
    state.next = next;
    add_state(identity, state);
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("sbinit_is_exited", $sformatf(
        {"with a message to go out, %0d times behind it and %0d times ahead ",
         "of it, and %0d dropped"}, ends_after_messages,
        ends_before_messages, messages.messages_dropped), UVM_LOW)
    if (messages.spoiler.sent_twice > 0)
      `uvm_info("message_sent_twice", $sformatf(
          "%0d messages out of place were the same as the one behind them",
          messages.spoiler.sent_twice), UVM_LOW)
    `uvm_info("reqs_left_pending", $sformatf(
        {"%0d wishes for less drift. Out of ACTIVE %0d were answered in time, ",
         "%0d flows finished at once and %0d after a while"},
        recalibration.repair_requests_made, recalibration.answers_in_time,
        recalibration.finishes_at_once,
        recalibration.finishes_after_waiting), UVM_LOW)
  endfunction

  virtual task run_phase(uvm_phase phase);
    training_state_e next = StateReset;
    fork
      messages.start(sequencer);
      report_faults();
      recalibration.serve();
    join_none
    forever begin
      if (next inside {StateTrainError, StateReset} &&
          status.state > StateSbInit && status.state != StateTrainError)
        status.retain_corrupted_messages();
      status.last_state = status.state;
      status.state = next;
      messages.state = next;
      message_spoiler::is_in_retrain = next == StatePhyRetrain;
      if (next == StateSbInit) message_spoiler::has_late_done = 0;
      if (next == StateSbInit && !power.is_on()) wake_up();
      if (next == StateLinkInit) status.keep_trained();
      messages.spoiler.is_x8 = status.is_x8();
      messages.spoiler.enter_state(next);
      state_port.write(next);
      `uvm_info("remote_state_summary", next.name(), UVM_LOW)
      if (next == StateTrainError || !states.exists(next)) end_training(next);
      else run_state(states[next], next);
    end
  endtask

  // Ends with the first of the end of the state, the design's request to end
  // the training and the time limit
  local task run_state(remote_state state, output training_state_e next);
    training_state_e wanted;
    bit is_through;
    bit is_refused;
    bit is_late;
    bit abandons_training;
    bit is_powered_off;
    sideband_packet packet;
    fork
      begin
        fork
          begin
            state.run(wanted);
            is_through = 1;
          end
          begin
            if (status.state inside {StateReset, StateSbInit}) wait (0);
            messages.await({SidebandMsgTrainErrorEntryReq}, packet);
            is_refused = 1;
          end
          begin
            if (has_time_limit()) #(local_residency_limit);
            else wait (0);
            is_late = 1;
          end
          begin
            @(messages.spoiler.abandons_training);
            abandons_training = 1;
          end
          begin
            @(power.lost);
            is_powered_off = 1;
          end
        join_any
        disable fork;
      end
    join
    next = StateTrainError;
    if (is_powered_off) power_off(next);
    else if (is_through && !(wanted == StateTrainError)) next = wanted;
    else if (is_refused) answer_trainerror();
    else if (status.state != StateSbInit) request_trainerror();
    else if (messages.has_pending_packets()) leave_sbinit();
  endtask

  // No handshake is required there, and both orders are allowed
  local task leave_sbinit();
    if (choices.finishes_before_trainerror()) begin
      messages.forget_queued_messages();
      messages.wait_until_sent();
      ends_after_messages++;
    end else begin
      ends_before_messages++;
      message_spoiler::has_late_done = messages.is_open(SidebandMsgSbInitDoneReq);
    end
  endtask

  local function bit has_time_limit();
    return !(status.state inside {StateReset, StateActive}) && !choices.is_paused;
  endfunction

  local task answer_trainerror();
    if (messages.spoiler.silences_end()) return;
    #(choices.answer_delay.draw() * 1ns + choices.extra_end_delay);
    messages.send(SidebandMsgTrainErrorEntryResp);
  endtask

  // Without a response the remote enters TRAINERROR on its own. Both sides may
  // send the request at the same time, and each then still responds to the
  // other
  local task request_trainerror();
    sideband_packet packet;
    rdi.break_link();
    transmitter.stop_responding();
    fork
      begin
        fork
          begin
            messages.send(SidebandMsgTrainErrorEntryReq);
            do begin
              messages.await({SidebandMsgTrainErrorEntryReq, SidebandMsgTrainErrorEntryResp},
                             packet);
              if (packet.message == SidebandMsgTrainErrorEntryReq) answer_trainerror();
            end while (packet.message != SidebandMsgTrainErrorEntryResp);
          end
          #(local_residency_limit);
        join_any
        disable fork;
      end
    join
  endtask

  local task report_faults();
    forever begin
      @(messages.spoiler.struck);
      fault_port.write(messages.spoiler);
    end
  endtask

  // All activity stops immediately, and pending messages are lost
  local task power_off(output training_state_e next);
    stop_everything();
    messages.wait_until_sent();
    next = StateReset;
  endtask

  local function void wake_up();
    messages.forget_received();
    power.restore();
  endfunction

  local function void stop_everything();
    transmitter.stop_responding();
    receiver.stop_judging();
    data_monitor.stop_watching();
    rdi.restart();
    adapter.restart();
  endfunction

  // Messages in transmission complete before RESET
  local task end_training(output training_state_e next);
    stop_everything();
    messages.send_late_message();
    #(choices.rest_in_trainerror);
    messages.wait_until_sent();
    next = StateReset;
  endtask
endclass
