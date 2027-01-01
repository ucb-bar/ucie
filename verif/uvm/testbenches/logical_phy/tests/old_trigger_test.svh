// Possible trigger occurs while RDI is down, and has ended before RDI is back
// in Reset. "The Physical Layer must not begin training unless" it observes a
// trigger after that, so the design has to stay in RESET until a new one. The
// old triggers are two patterns of the remote followed by silence, and a Start
// that software clears. A Start that is still set has to start a training
class old_trigger_test extends link_up_test;
  localparam int unsigned EPISODES = 9;
  localparam int unsigned PATTERNS = 2;
  localparam int unsigned SET_CLOCKS_MOST = 200;
  localparam int unsigned REST_NS_MOST = 3000;
  localparam logic [3:0] RESET_CODE = 0;

  // Design stays in this state while RDI is in LinkError
  localparam logic [3:0] TRAINERROR_CODE = 7;

  // Measured from RDI in Reset or from the end of the minimum time in RESET.
  // The spec has no value
  localparam realtime LONGEST_START = 1us;

  typedef enum int {EarlyTriggerRemotePattern, EarlyTriggerStartWithdrawn,
      EarlyTriggerStartKept} early_trigger_e;

  `uvm_component_utils(old_trigger_test)

  covergroup triggers with function sample(early_trigger_e trigger,
                                           state_status_e state);
    option.per_instance = 1;
    option.comment = "a trigger while RDI is down";
    kind: coverpoint trigger;
    comes_in: coverpoint state {
      bins states[] = {StatusLinkReset, StatusDisabled, StatusLinkError};
    }
    both: cross kind, comes_in;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    triggers = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();

    // Remote starts a training only when an episode requests it
    cfg.remote.starts_training = 0;
  endfunction

  virtual task run_stimulus();
    state_status_e states[] = '{StatusLinkReset, StatusDisabled,
                                StatusLinkError};
    super.run_stimulus();
    for (int unsigned i = 0; i < EPISODES; i++) begin
      early_trigger_e trigger = early_trigger_e'(i % 3);
      state_status_e state = states[i / 3];
      `uvm_info("link_error_episode", $sformatf("%s in %s", trigger.name(), state.name()),
                UVM_LOW)
      env.remote.hold_in_reset(1);
      go_down(state);
      rest();
      give(trigger);
      rest();
      come_back(trigger);
      triggers.sample(trigger, state);
      env.remote.hold_in_reset(0);
      if (trigger != EarlyTriggerStartKept) start_training();
      bring_up_link();
      exchange_data();
    end
  endtask

  local task go_down(state_status_e state);
    rdi_state_sequence change = rdi_state_sequence::type_id::create("change");
    env.training_ends.may_fail_trainings = 1;
    if (state == StatusLinkError) take_link_down();
    else begin
      change.goal = state == StatusDisabled ? RequestDisabled :
                                               RequestLinkReset;
      change.start(env.adapter.sequencer);
    end
    wait (rdi_vif.pl_state_sts === state &&
          control_vif.link_state inside {RESET_CODE, TRAINERROR_CODE} &&
          env.remote.status.state == StateReset);
    env.training_ends.may_fail_trainings = 0;
  endtask

  local task rest();
    #($urandom_range(REST_NS_MOST) * 1ns);
  endtask

  local task give(early_trigger_e trigger);
    if (trigger == EarlyTriggerRemotePattern) begin
      repeat (PATTERNS) env.remote.messages.send_pattern();
      return;
    end
    @(control_vif.cb);
    write_start();
    if (trigger == EarlyTriggerStartKept) return;
    repeat ($urandom_range(SET_CLOCKS_MOST, 1)) @(control_vif.cb);
    control_vif.cb.starts_training <= 0;
  endtask

  // Local Adapter requests Active only to take RDI to Reset, and withdraws
  // the request before a training could start
  local task come_back(early_trigger_e trigger);
    realtime longest = cfg.reset_minimum() * logical_phy_config::CLOCK_PERIOD +
                       LONGEST_START;
    leave_to_reset();
    wait (control_vif.link_state === RESET_CODE);
    fork
      begin
        fork
          wait (control_vif.link_state !== RESET_CODE);
          #(longest);
        join_any
        disable fork;
      end
    join
    if (trigger != EarlyTriggerStartKept) begin
      if (control_vif.link_state !== RESET_CODE)
        `uvm_error("stale_trigger_discarded", $sformatf(
            "expected RESET without a new trigger, actual a training for %s",
            trigger.name()))
      return;
    end
    if (control_vif.link_state === RESET_CODE)
      `uvm_error("early_start_is_remembered", $sformatf(
          "expected a training within %0t of Reset, actual none", longest))
    @(control_vif.cb);
    control_vif.cb.starts_training <= 0;
  endtask
endclass
