// Software has disabled the time limits, and one side takes longer than 24 bits
// can count in cycles, which is 21 ms. No limit may become active when such a
// counter wraps, so the wait ends with the response and the link continues
class timers_off_test extends link_up_test;
  // Rules for time limits must not expect a timeout in this run
  localparam int unsigned NO_LIMIT = 20000000;
  localparam realtime WAIT = 21.3ms;
  localparam realtime PIN_SETTLES = 5ns;
  localparam time LONGEST_RUN = 60ms;

  local int unsigned clocks_to_wait = WAIT / logical_phy_config::CLOCK_PERIOD;
  local int unsigned data_clocks_to_wait;

  typedef enum int {UnlimitedWaitExitResp, UnlimitedWaitStallAck, UnlimitedWaitClkAck,
      UnlimitedWaitLinkError,
                UnlimitedWaitStallAckInLinkError, UnlimitedWaitRecalibrationStart,
                UnlimitedWaitRecalibrationAdjustment} unlimited_wait_e;

  local slow_stall_driver driver;
  local virtual rdi_if rdi_vif;

  `uvm_component_utils(timers_off_test)

  covergroup waits with function sample(unlimited_wait_e what);
    option.per_instance = 1;
    option.comment = "a wait of 21 ms without a limit";
    wait_for: coverpoint what;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    waits = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.state_timeout = NO_LIMIT;
    cfg.has_timers_off = 1;
    cfg.adjusts_at_runtime = 1;
    cfg.remote.adjusts_at_runtime = 1;
    cfg.post_randomize();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    rdi_adapter_driver::type_id::set_inst_override(
        slow_stall_driver::get_type(), "env.adapter.driver", this);
    super.build_phase(phase);
    uvm_top.set_timeout(LONGEST_RUN);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    if (!uvm_config_db #(virtual rdi_if)::get(this, "", "vif", rdi_vif))
      `uvm_fatal("missing_interface", "no rdi_if named vif")
    if (!$cast(driver, env.adapter.driver))
      `uvm_fatal("driver_state", "the local Adapter has a different driver")
  endfunction

  virtual task run_stimulus();
    unlimited_wait_e what;
    what = unlimited_wait_e'($get_initial_random_seed() % what.num());
    control_vif.recal_enable = 1;
    super.run_stimulus();
    `uvm_info("long_delay", what.name(), UVM_LOW)
    measure_clocks();
    waits.sample(what);
    case (what)
      UnlimitedWaitExitResp: begin
        env.remote.rdi.holds_exit_answer = 1;
        fork
          go_to(RequestLinkReset, StatusLinkReset);
          #(WAIT) env.remote.rdi.holds_exit_answer = 0;
        join
      end
      UnlimitedWaitStallAck: begin
        driver.stall_delay.set_range(data_clocks_to_wait,
                                     data_clocks_to_wait);
        fork
          go_to(RequestLinkReset, StatusLinkReset);
          @(posedge rdi_vif.lp_stallack) driver.answer_as_usual();
        join
      end
      UnlimitedWaitClkAck: wait_for_clock();
      UnlimitedWaitLinkError: begin
        env.training_ends.may_fail_trainings = 1;
        end_link();
        #(WAIT);
      end
      UnlimitedWaitStallAckInLinkError: begin
        env.training_ends.may_fail_trainings = 1;
        driver.stall_delay.set_range(data_clocks_to_wait,
                                     data_clocks_to_wait);
        end_link();
        wait (rdi_vif.pl_stallreq === 0 && rdi_vif.lp_stallack === 0);
        driver.answer_as_usual();
      end
      default: recalibrate(what);
    endcase
    env.training_ends.may_fail_trainings = 0;
    bring_up_link();
    exchange_data();
  endtask

  // Local Adapter doesn't acknowledge the clock request of a training, and
  // the remote ends that training. "Physical Layer must wait for lp_clk_ack
  // before performing another state transition"
  local task wait_for_clock();
    rdi_state_sequence active = rdi_state_sequence::type_id::create("active");
    realtime start;
    env.training_ends.may_fail_trainings = 1;
    end_link();
    active.goal = RequestActive;
    fork
      active.start(env.adapter.sequencer);
    join_none
    wait (rdi_vif.pl_state_sts === StatusReset);
    wait (rdi_vif.lp_clk_ack === 0);
    driver.clock_delay.set_range(clocks_to_wait, clocks_to_wait);
    wait (rdi_vif.pl_clk_req === 1);
    start = $realtime;
    wait (env.remote.status.state == StateMbTrainValVref ||
          rdi_vif.pl_state_sts === StatusLinkError);
    if (rdi_vif.pl_state_sts === StatusLinkError)
      `uvm_fatal("wait_without_limit", $sformatf(
          "expected a training without lp_clk_ack, actual LinkError after %0t",
          $realtime - start))

    // Remote accepts this event only after it has entered the state
    #(PIN_SETTLES);
    -> env.remote.messages.spoiler.abandons_training;
    wait (rdi_vif.pl_state_sts === StatusLinkError);
    `uvm_info("long_delay", $sformatf("in LinkError after %0t, response 0b%b",
        $realtime - start, rdi_vif.lp_clk_ack), UVM_LOW)
    wait (rdi_vif.pl_state_sts !== StatusLinkError);
    if (rdi_vif.lp_clk_ack !== 1 || $realtime - start < WAIT * 0.9)
      `uvm_error("wait_without_limit", $sformatf(
          "expected LinkError until lp_clk_ack, actual up to %0t, response 0b%b",
          $realtime - start, rdi_vif.lp_clk_ack))
    driver.answer_as_usual();
  endtask

  // Frequency of the data clock depends on the rate
  local task measure_clocks();
    realtime start;
    localparam int unsigned CLOCKS = 16;
    @(rdi_vif.monitor_transmit_cb) start = $realtime;
    repeat (CLOCKS) @(rdi_vif.monitor_transmit_cb);
    data_clocks_to_wait = WAIT * CLOCKS / ($realtime - start);
  endtask

  local task go_to(state_request_e goal, state_status_e status);
    rdi_state_sequence change = rdi_state_sequence::type_id::create("change");
    realtime start = $realtime;
    change.goal = goal;
    change.start(env.adapter.sequencer);
    if (change.final_status != status || $realtime - start < WAIT * 0.9)
      `uvm_error("wait_without_limit", $sformatf(
          "expected %s after %0t, actual %s after %0t", status.name(), WAIT,
          status_name(change.final_status), $realtime - start))
  endtask

  // Follows the registers, as software does
  local task recalibrate(unlimited_wait_e what);
    remote_recalibration remote = env.remote.recalibration;
    realtime start = $realtime;
    remote.slow_request = what == UnlimitedWaitRecalibrationStart ?
        SidebandMsgRecalTrackPatternInitReq : SidebandMsgRecalTrackTxAdjustReq;
    remote.slow_answer = WAIT;
    pulse_start();
    do @(control_vif.cb); while (control_vif.cb.recal_is_tracking !== 1);
    if (what == UnlimitedWaitRecalibrationAdjustment) begin
      control_vif.cb.recal_adjustment <= 1;
      control_vif.cb.recal_adjust <= 1;
    end else control_vif.cb.recal_finish <= 1;
    @(control_vif.cb);
    control_vif.cb.recal_adjust <= 0;
    control_vif.cb.recal_finish <= 0;
    do @(control_vif.cb); while (control_vif.cb.recal_busy !== 0);
    remote.slow_request = SidebandMsgUndefined;
    if (control_vif.cb.recal_timed_out !== 0 || $realtime - start < WAIT * 0.9 ||
        env.remote.status.state != StateActive)
      `uvm_error("wait_without_limit", $sformatf(
          "expected %s to end well after %0t, actual timeout 0b%b after %0t",
          what.name(), WAIT, control_vif.cb.recal_timed_out, $realtime - start))
  endtask

  local task pulse_start();
    @(control_vif.cb);
    control_vif.cb.recal_start <= 1;
    @(control_vif.cb);
    control_vif.cb.recal_start <= 0;
  endtask
endclass
