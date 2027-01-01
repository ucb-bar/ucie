// Training is interrupted directly after the design was requested to sample a
// pattern, and the remote's clock never runs for it. In the next training the
// PHY switches to its own clock at a random time and starts that clock at a
// random phase relative to the controller's clock. The request of the first
// training must have no effect on the second one
class cut_training_test extends link_up_test;
  localparam int unsigned SHORT_TIMEOUT = 24000;
  localparam int unsigned EPISODES = 14;

  // Remote starts its pattern late, so its clock stays parked. The spec
  // allows this, because it defines no time from the response to the pattern
  localparam int unsigned PATTERN_NS_LEAST = 1000;
  localparam int unsigned PATTERN_NS_MOST = 4000;

  // Starts at the message and extends past the design's response to it
  localparam int unsigned CLOCKS_TO_CUT_MOST = 120;

  // PHY responds before the remote's first message in REPAIRCLK has arrived
  // or after it, because the design starts to sample with the later of the two.
  // The clock starts up to ten cycles before or after the response, in quarters
  // of a cycle and more often close to it
  localparam int unsigned QUARTER_CLOCK_PS = 312;
  localparam int QUARTERS_MOST = 40;
  localparam int CLOSE_QUARTERS = 12;
  localparam int unsigned QUICK_NS_MOST = 20;
  localparam int unsigned SLOW_NS_LEAST = 120;
  localparam int unsigned SLOW_NS_MOST = 300;
  localparam int unsigned BACK_NS_MOST = 200;

  // Two of three switches after an interruption start the clock at a random
  // time within the cycle after a late response, which arrives an even number
  // of cycles after the request. The response itself takes one more cycle
  localparam int unsigned ANSWER_STEP_NS = 5;
  localparam int unsigned OUR_CLOCK_PS = 1250;

  // Alternatively the clock runs for some time before the response
  localparam int unsigned EARLY_NS_MOST = 50;

  typedef enum int {TrainingBreakLocalLinkError, TrainingBreakRemoteTrainError} training_break_e;

  // All messages that request the design to sample a pattern
  localparam int unsigned STARTS = 6;
  localparam sideband_msg_e start_messages[STARTS] = '{
      SidebandMsgMbInitRepairClkInitReq, SidebandMsgMbInitRepairValInitReq,
      SidebandMsgMbInitReversalMbClearErrorReq, SidebandMsgLfsrClearErrorReq,
      SidebandMsgStartTxInitDToCPointTestReq,
      SidebandMsgStartRxInitDToCPointTestResp};

  local virtual rdi_if rdi_vif;
  local virtual word_port_if word_port_vif;
  local slow_stall_driver driver;
  local exit_watch watch;

  `uvm_component_utils(cut_training_test)

  covergroup cuts with function sample(training_state_e state, training_break_e cause);
    option.per_instance = 1;
    option.comment = "A training that ends with a pattern still pending";
    in_state: coverpoint state {
      bins states[] = {StateMbInitRepairClk, StateMbInitRepairVal, StateMbInitReversalMb,
                       StateMbInitRepairMb, StateMbTrainValVref, StateMbTrainDataVref,
                       StateMbTrainValTrainCenter, StateMbTrainValTrainVref,
                       StateMbTrainDataTrainCenter1, StateMbTrainDataTrainVref,
                       StateMbTrainRxDeskew, StateMbTrainDataTrainCenter2};
    }
    cut_by: coverpoint cause;
    ways: cross in_state, cut_by;
  endgroup

  // In quarters of the controller's clock cycle
  covergroup switches with function sample(int first_edge, bit returns_to_reset,
                                           bit is_running);
    option.per_instance = 1;
    option.comment = "The first edge of the clock relative to the PHY's response";
    edge_after: coverpoint first_edge iff (!returns_to_reset) {
      bins early = {[$:-CLOSE_QUARTERS-1]};
      bins close[] = {[-CLOSE_QUARTERS:CLOSE_QUARTERS]};
      bins late = {[CLOSE_QUARTERS+1:$]};
    }
    back_to_running: coverpoint is_running iff (returns_to_reset);
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    cuts = new();
    switches = new();
  endfunction

  protected virtual function void adjust_config();
    data_rate_e rate = cfg.maximum_rate;
    super.adjust_config();
    if ($urandom_range(1)) cfg.maximum_rate = rate;
    cfg.state_timeout = SHORT_TIMEOUT;
    cfg.may_fail_trainings = 1;
    cfg.post_randomize();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    rdi_adapter_driver::type_id::set_inst_override(
        slow_stall_driver::get_type(), "env.adapter.driver", this);
    super.build_phase(phase);
    watch = exit_watch::type_id::create("watch", this);
    if (!uvm_config_db #(virtual rdi_if)::get(this, "", "vif", rdi_vif) ||
        !uvm_config_db #(virtual word_port_if)::get(this, "", "words", word_port_vif))
      `uvm_fatal("missing_interface", "an interface of the testbench is missing")
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.adapter.event_port.connect(watch.event_imp);
    env.sideband.packet_port.connect(watch.packet_imp);
    if (!$cast(driver, env.adapter.driver))
      `uvm_fatal("driver_state", "the local Adapter has a different driver")
  endfunction

  virtual task run_stimulus();
    draw_switch();
    fork
      watch_switch();
      watch_switch_back();
    join_none
    super.run_stimulus();
    repeat (EPISODES) begin
      end_link();
      cut_training();
      if ($urandom_range(2) != 0) aim_switch();

      // From this point on no training may fail
      env.training_ends.may_fail_trainings = 0;
      bring_up_link();
      exchange_data();
      env.training_ends.may_fail_trainings = 1;
    end
  endtask

  local task cut_training();
    rdi_state_sequence active = rdi_state_sequence::type_id::create("active");
    training_state_e state;
    training_break_e cause;
    if (!std::randomize(cause))
      `uvm_fatal("randomize_failed", "no legal value of cause")
    if (!std::randomize(state) with {
      state inside {StateMbInitRepairClk, StateMbInitRepairVal, StateMbInitReversalMb,
                    StateMbInitRepairMb, StateMbTrainValVref, StateMbTrainDataVref,
                    StateMbTrainValTrainCenter, StateMbTrainValTrainVref,
                    StateMbTrainDataTrainCenter1, StateMbTrainDataTrainVref,
                    StateMbTrainRxDeskew, StateMbTrainDataTrainCenter2};
    })
      `uvm_fatal("randomize_failed", "no legal value of state")

    // In these states the remote's Receiver is tested, and the design samples a
    // pattern only in a test of its own
    env.tuner.runs_tests =
        state inside {StateMbTrainValVref, StateMbTrainDataVref, StateMbTrainValTrainVref,
                      StateMbTrainDataTrainVref, StateMbTrainRxDeskew};
    active.goal = RequestActive;
    fork
      active.start(env.adapter.sequencer);
    join_none
    wait (env.remote.status.state == state);
    if ($urandom_range(3) != 0)
      cfg.remote.pattern_delay.set_range(PATTERN_NS_LEAST, PATTERN_NS_MOST);
    wait_for_start();
    repeat ($urandom_range(CLOCKS_TO_CUT_MOST)) @(rdi_vif.monitor_cb);
    `uvm_info("training_cut", $sformatf("%s in %s, clock %s", cause.name(),
        env.remote.status.state.name(),
        env.remote.transmitter.is_busy() ? "running" : "parked"), UVM_LOW)
    cuts.sample(env.remote.status.state, cause);
    if (cause == TrainingBreakLocalLinkError) driver.breaks_link = 1;
    else -> env.remote.messages.spoiler.abandons_training;
    wait (env.remote.status.state == StateReset);
    cfg.remote.pattern_delay.set_range(0, 0);
    env.tuner.runs_tests = 0;
    #(1us);
  endtask

  local task wait_for_start();
    bit has_started;
    training_state_e state = env.remote.status.state;
    watch.start_over();
    while (!has_started && env.remote.status.state == state) begin
      @(rdi_vif.monitor_cb);
      foreach (start_messages[i])
        if (watch.was_asked(start_messages[i])) has_started = 1;
    end
  endtask

  // Delays of the PHY apply to one switch only, so each switch gets
  // separate ones
  local function void draw_switch();
    int most = $urandom_range(1) ? QUARTERS_MOST : CLOSE_QUARTERS;
    int quarters = int'($urandom_range(2 * most)) - most;
    int unsigned answer_ns = $urandom_range(2) == 0 ?
        $urandom_range(QUICK_NS_MOST) :
        $urandom_range(SLOW_NS_MOST, SLOW_NS_LEAST);
    int delay = quarters * int'(QUARTER_CLOCK_PS);
    if ($urandom_range(2) == 0)
      delay = -int'($urandom_range(EARLY_NS_MOST)) * 1000;
    delay += answer_ns * 1000;
    cfg.phy.local_clock_delay = delay < 0 ? 0 : delay;
    cfg.phy_port.switch_over_ns = answer_ns;
    use_late_clock();
  endfunction

  // Not set by any regression test. The PHY responds immediately, which takes
  // one cycle, and starts its clock this much later, to determine the latest
  // clock start that the design tolerates
  local function void use_late_clock();
    int unsigned late_ns;
    if (!$value$plusargs("LATE_CLOCK_NS=%0d", late_ns)) return;
    cfg.phy.local_clock_delay = late_ns * 1000 + OUR_CLOCK_PS;
    cfg.phy_port.switch_over_ns = 0;
    cfg.phy_port.short_ns = 0;
  endfunction

  local function void aim_switch();
    int unsigned answer_ns = ANSWER_STEP_NS *
        $urandom_range(SLOW_NS_MOST / ANSWER_STEP_NS,
                       SLOW_NS_LEAST / ANSWER_STEP_NS);
    cfg.phy.local_clock_delay = answer_ns * 1000 + OUR_CLOCK_PS +
                              $urandom_range(OUR_CLOCK_PS);
    cfg.phy_port.switch_over_ns = answer_ns;
    use_late_clock();
  endfunction

  local task watch_switch();
    realtime answered_at;
    realtime started_at;
    forever begin
      wait (word_port_vif.requests_local_clock === 1);
      fork
        begin
          wait (word_port_vif.uses_local_clock === 1);
          answered_at = $realtime;
          cfg.phy_port.short_ns = $urandom_range(BACK_NS_MOST);
        end
        begin
          @(posedge word_port_vif.receive_clock);
          started_at = $realtime;
        end
      join
      switches.sample(
          $rtoi((started_at - answered_at) / 1ps) / int'(QUARTER_CLOCK_PS), 0,
          0);
      `uvm_info("rate_switched", $sformatf(
          "first edge %0t after the response, set to %0d ps",
                                      started_at - answered_at,
                                      cfg.phy.local_clock_delay), UVM_HIGH)
      wait (word_port_vif.requests_local_clock === 0);
      draw_switch();
    end
  endtask

  local task watch_switch_back();
    forever begin
      @(negedge word_port_vif.uses_local_clock);
      cfg.phy_port.short_ns = 0;
      switches.sample(0, 1, env.remote.transmitter.is_busy());
    end
  endtask
endclass
