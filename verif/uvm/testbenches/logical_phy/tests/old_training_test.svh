// Local Adapter with its next request for LinkReset or Disabled held until
// a test releases it, so that the test controls the cycle of the request
class gated_adapter_driver extends layer_upper_driver #(virtual rdi_if);
  bit holds_request;

  // Request that the driver would show without the hold. The driver
  // randomizes a delay for each change, so it must not start again with this
  // one
  local logic [3:0] held = RequestNop;

  `uvm_component_utils(gated_adapter_driver)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void step_engines();

    // Driver keeps its clock active for the held request
    if (held != RequestNop) own_clock.need();
    super.step_engines();
    if (holds_request) begin
      if (!(next.lp_state_req inside {RequestLinkReset, RequestDisabled}))
        return;
      held = next.lp_state_req;
      next.lp_state_req = RequestNop;
    end else if (held != RequestNop && own_clock.is_requested()) begin
      next.lp_state_req = held;
      held = RequestNop;
    end
  endfunction
endclass

// RDI goes down while a training runs, or leaves LinkError while the LTSM is
// still in TRAINERROR, and the local Adapter requests Active again as soon as
// possible. The old training has to end, and has to complete SBINIT first if
// RDI went down there. The new request must not be lost, and a separate
// training follows. training_trigger_checker checks both
class old_training_test extends link_up_test;
  localparam int unsigned SHORT_TIMEOUT = 24000;
  localparam int unsigned EPISODES = 4;
  localparam int unsigned CLOCKS_BEFORE = 4;
  localparam int unsigned CLOCKS_BEHIND = 1;
  localparam realtime SLOWEST_END = 5us;

  // LinkError long enough for the handshake into TRAINERROR, with an access
  // that is on the wires when it ends. No sideband packet may be truncated, so
  // the LTSM stays in TRAINERROR for that long
  localparam int unsigned LINKERROR_CLOCKS = 2000;
  localparam int unsigned ACCESS_NS_BEFORE = 200;

  localparam logic [3:0] RESET_CODE = 0;
  localparam logic [3:0] SBINIT_CODE = 1;

  local logic [3:0] request_ltsm_state;
  local realtime time_in_reset;
  local gated_adapter_driver driver;

  `uvm_component_utils(old_training_test)

  covergroup asked_anew with function sample(training_state_e state,
                                             bit is_disabled,
                                             logic [3:0] still_in);
    option.per_instance = 1;
    option.comment = "RDI down and in Reset again before a training is over";
    began_in: coverpoint state {
      bins sbinit = {StateSbInit};
      bins mbinit = {[StateMbInitParam:StateMbInitRepairMb]};
      bins mbtrain = {[StateMbTrainValVref:StateMbTrainLinkSpeed]};
    }
    way: coverpoint is_disabled;
    asked: coverpoint still_in {
      bins in_training = {[1:4]};
      bins in_trainerror = {7};
      bins in_reset = {0};
    }
    both: cross began_in, way;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    asked_anew = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.state_timeout = SHORT_TIMEOUT;
    cfg.may_fail_trainings = 1;
    cfg.remote.starts_training = 0;
    cfg.post_randomize();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    rdi_adapter_driver::type_id::set_inst_override(
        gated_adapter_driver::get_type(), "env.adapter.driver", this);
    super.build_phase(phase);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    if (!$cast(driver, env.adapter.driver))
      `uvm_fatal("driver_state", "the local Adapter has a different driver")
  endfunction

  // Remote can't send a request in SBINIT and the design's own request
  // needs a response there, so RDI goes down only around the cycle in which
  // SBINIT begins. Each round is one cycle closer, and the rounds continue past
  // it
  virtual task run_stimulus();
    super.run_stimulus();
    fork
      watch_requests();
    join_none
    measure_reset();
    for (int unsigned i = 0; i < CLOCKS_BEFORE + CLOCKS_BEHIND; i++) begin
      go_down_at_start(CLOCKS_BEFORE - i, 0);
      go_down_at_start(CLOCKS_BEFORE - i, 1);
    end
    for (int unsigned i = 0; i < EPISODES; i++)
      go_down_later(training_state_e'($urandom_range(
                        32'(StateMbTrainLinkSpeed), 32'(StateMbInitParam))), i % 2);
    write_timers(control_vif.state_timeout, control_vif.handshake_timeout,
                 control_vif.reset_minimum, LINKERROR_CLOCKS);
    for (int unsigned i = 0; i < EPISODES; i++) request_in_trainerror();
  endtask

  // State of the LTSM when the Adapter requests the next training
  local task watch_requests();
    logic [3:0] request = RequestNop;
    forever begin
      @(rdi_vif.lp_state_req);
      if (request === RequestNop && rdi_vif.pl_state_sts === StatusReset &&
          rdi_vif.lp_state_req === RequestActive)
        request_ltsm_state = control_vif.link_state;
      request = rdi_vif.lp_state_req;
    end
  endtask

  // Time from RESET to SBINIT if Start is already set
  local task measure_reset();
    realtime since;
    end_link();
    leave_to_reset();
    wait (control_vif.link_state === RESET_CODE);
    since = $realtime;
    start_training();
    wait (control_vif.link_state === SBINIT_CODE);
    time_in_reset = $realtime - since;
    bring_up_link();
    exchange_data();
  endtask

  local task go_down_at_start(int clocks_before, bit is_disabled);
    realtime since;
    end_link();
    leave_to_reset();
    wait (control_vif.link_state === RESET_CODE);
    since = $realtime;
    start_training();
    driver.holds_request = 1;
    request_ltsm_state = 'x;
    fork
      start_request_of(is_disabled ? RequestDisabled : RequestLinkReset);
      begin
        #(time_in_reset - clocks_before * logical_phy_config::CLOCK_PERIOD -
          ($realtime - since));
        driver.holds_request = 0;
      end
    join
    bring_up_link();
    tell(StateSbInit, is_disabled, $sformatf("%0d clocks ahead", clocks_before));
  endtask

  local task go_down_later(training_state_e state, bit is_disabled);
    state_status_e wanted = is_disabled ? StatusDisabled : StatusLinkReset;
    bit remote_sends_request = $urandom_range(1);
    end_link();
    leave_to_reset();
    cfg.remote.extra_end_delay = SLOWEST_END;
    start_training();
    wait (env.remote.status.state == state);
    if (remote_sends_request)
      env.remote.messages.send(is_disabled ? SidebandMsgLinkMgmtRdiReqDisable :
                                             SidebandMsgLinkMgmtRdiReqLinkReset);
    else start_request_of(is_disabled ? RequestDisabled : RequestLinkReset);
    wait (rdi_vif.pl_state_sts === wanted);
    request_ltsm_state = 'x;
    bring_up_link();
    cfg.remote.extra_end_delay = 0;
    tell(state, is_disabled, remote_sends_request ? "by the remote" : "by us");
  endtask

  local task request_in_trainerror();
    sideband_register_sequence access =
        sideband_register_sequence::type_id::create("access");
    if (!access.randomize() with {accesses == 4;})
      `uvm_fatal("randomize_failed", "accesses")
    fork
      take_link_down();
    join_none
    wait (rdi_vif.pl_state_sts === StatusLinkError);
    request_ltsm_state = 'x;
    #(LINKERROR_CLOCKS * logical_phy_config::CLOCK_PERIOD -
      $urandom_range(ACCESS_NS_BEFORE) * 1ns);
    fork
      access.start(env.adapter_messages.bus.sequencer);
    join_none
    start_training();
    bring_up_link();
    env.adapter_messages.bus.sequencer.release_all();
    `uvm_info("link_error_episode", $sformatf(
        "LinkError, requested again in %0d", request_ltsm_state), UVM_LOW)
    exchange_data();
  endtask

  local task tell(training_state_e state, bit is_disabled, string how);
    `uvm_info("link_error_episode", $sformatf("%s in %s, requested %s, again in %0d",
        is_disabled ? "Disabled" : "LinkReset", state.name(), how, request_ltsm_state),
        UVM_LOW)
    asked_anew.sample(state, is_disabled, request_ltsm_state);
    exchange_data();
  endtask

  local task start_request_of(state_request_e goal);
    rdi_state_sequence change = rdi_state_sequence::type_id::create("change");
    change.goal = goal;
    change.start(env.adapter.sequencer);
  endtask
endclass
