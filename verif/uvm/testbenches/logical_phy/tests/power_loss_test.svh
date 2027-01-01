// Remote loses its power during a sideband message, while the link is up or
// in a training. It restarts after its residency in RESET. No combination of
// two partial messages may be accepted, and the link comes up again
class power_loss_test extends message_fault_test;
  localparam int unsigned WRITES_MOST = 3;

  // Time for which the design doesn't detect the loss, as a share of the
  // remote's residency in RESET. The remote's pattern then arrives while the
  // link is still in Active
  localparam int unsigned UNAWARE_PERCENT_MOST = 300;

  localparam realtime PACKETS_THROUGH = 5us;

  // After some interruptions the remote sends nothing for the 4 ms of the spec
  localparam time LONGEST_RUN = 60ms;

  `uvm_component_utils(power_loss_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    uvm_top.set_timeout(LONGEST_RUN);
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.announces_linkerror = 0;
    cfg.remote.starts_training = 1;
  endfunction

  // Every fourth seed keeps the design in Active until the remote has
  // restarted, after a header without its data. The remote's first word is then
  // a separate word
  localparam int unsigned SEEDS_ALIKE = 4;

  // No link requires this many time limits of a state
  localparam int unsigned TIMES_OUT_MOST = 40;
  localparam realtime SILENCE = 4ms;
  local bit has_waited_long;

  protected virtual task run_episode();
    if (!has_waited_long && $get_initial_random_seed() % SEEDS_ALIKE == 0)
      drop_in_active(.is_long(1));
    else if ($urandom_range(1)) drop_in_active();
    else drop_in_training();
    exchange_data();
    write_registers();
    #(PACKETS_THROUGH);
  endtask

  local task write_registers();
    repeat ($urandom_range(WRITES_MOST, 1))
      env.remote.messages.write_register();
  endtask

  // Actions of the restarted remote while the design is still in Active
  protected virtual task remote_is_back();
  endtask

  protected task drop_in_active(bit is_long = 0);
    has_waited_long |= is_long;
    env.remote.power.falls_between_parts = is_long;
    write_registers();
    catcher.start_fault();
    spoiler.note_fault(MessageFaultPowerLoss, StateActive);
    env.remote.messages.write_register(.removes_power(1));
    #($urandom_range(UNAWARE_PERCENT_MOST) * env.remote.residency_minimum /
      PERCENT);
    if (is_long) #(SILENCE);
    remote_is_back();
    if (env.adapter.monitor.link.status != StatusActive)
      `uvm_error("active_held", $sformatf(
          "expected Active until a request of the design, actual %s",
          status_name(env.adapter.monitor.link.status)))
    notify_local_side();
    bring_up_link();
    report_episode("ACTIVE");
  endtask

  local task notify_local_side();
    randcase
      1: take_link_down();
      1: start_training();
      1: begin
        rdi_state_sequence change =
            rdi_state_sequence::type_id::create("change");
        change.goal = RequestRetrain;
        change.start(env.adapter.sequencer);
      end
    endcase
    wait (env.adapter.monitor.link.status != StatusActive);
  endtask

  local task drop_in_training();
    training_state_e state;
    int unsigned failed_before;
    do state = draw_state(); while (state == StateLinkInit);

    // Repair disables Lanes, so it requires a link with all Lanes
    if (state != StatePhyRetrain) end_link();
    if (state == StateMbTrainRepair) bring_up_link();
    if (state inside {StatePhyRetrain, StateMbTrainRepair})
      cfg.remote.repair_percent = PERCENT;
    failed_before = env.training_ends.trainings_failed;
    catcher.start_fault();
    spoiler.arm(MessageFaultPowerLoss, state);
    if (state inside {StatePhyRetrain, StateMbTrainRepair}) retrain_link();
    bring_up_in_time(state);
    cfg.remote.repair_percent = 0;
    if (!spoiler.has_struck)
      `uvm_error("injected_fault_activated", $sformatf("expected a cut in %s",
                                           state.name()))

    // From SBINIT the design may continue with the restarted remote
    else if (state != StateSbInit &&
             env.training_ends.trainings_failed == failed_before)
      `uvm_error("injected_fault_detected", $sformatf(
          "expected TRAINERROR after the cut in %s", state.name()))
    spoiler.disarm();
    report_episode(state.name());
  endtask

  // Design that never times out would block the run
  local task bring_up_in_time(training_state_e state);
    bit is_up;
    fork
      begin
        fork
          begin
            bring_up_link();
            is_up = 1;
          end
          begin
            #(TIMES_OUT_MOST * cfg.state_timeout *
              logical_phy_config::CLOCK_PERIOD);

            // Remote is absent for this long after a header without data
            if (env.remote.power.is_between_parts) #(SILENCE);
          end
        join_any
        disable fork;
      end
    join
    if (!is_up)
      `uvm_fatal("injected_fault_detected", $sformatf(
          "expected a new link after the cut in %s, actual none", state.name()))
  endtask

  local function void report_episode(string place);
    `uvm_info("link_error_episode", $sformatf("power lost in %s after %0d bits%s", place,
        env.remote.power.bits_sent, env.remote.power.is_between_parts ?
        ", between parts" : ""), UVM_LOW)
  endfunction
endclass
