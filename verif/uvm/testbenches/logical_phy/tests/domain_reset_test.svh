// Local die gets a Domain Reset in each state of a training, in RESET and
// with the link up. The remote is reset at about the same time, or it detects
// the reset by its own time limit. The link comes up again each time
class domain_reset_test extends link_up_test;
  localparam int unsigned SHORT_TIMEOUT = 24000;
  localparam int unsigned LONGER_RESET_PERCENT = 125;
  localparam int unsigned EPISODES = 10;
  localparam int unsigned PAUSE_NS_MOST = 600;
  localparam int unsigned RESET_CLOCKS_LEAST = 5;
  localparam int unsigned RESET_CLOCKS_MOST = 200;

  // The two dies aren't reset simultaneously
  localparam int unsigned APART_NS_MOST = 1000;

  // Remaining states, so that no state repeats before all of them were used
  // once
  local training_state_e states_left[$];

  protected sideband_cut_watch sideband_cuts;

  // Failed trainings since the start of the current bring-up
  protected int unsigned failures_seen;

  localparam time LONGEST_RUN = 100ms;

  `uvm_component_utils(domain_reset_test)

  covergroup resets with function sample(training_state_e state,
                                         bit with_remote);
    option.per_instance = 1;
    option.comment = "LTSM-01, Domain Reset from any state";
    from: coverpoint state {
      bins states[] = {[StateReset:StateMbTrainLinkSpeed], StateLinkInit, StateActive,
                       StatePhyRetrain};
    }
    both: coverpoint with_remote;
    from_and_both: cross from, both {
      // Remote in ACTIVE gets no indication that the other die was reset, and
      // from LINKINIT it may enter ACTIVE before it can detect the reset
      ignore_bins unaware = binsof(from) intersect {StateLinkInit, StateActive} &&
          binsof(both) intersect {0};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    resets = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.state_timeout = SHORT_TIMEOUT;
    cfg.may_fail_trainings = 1;
    cfg.announces_linkerror = 0;
    cfg.post_randomize();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);

    // After some interruptions the remote sends nothing for the 4 ms of the
    // spec
    uvm_top.set_timeout(LONGEST_RUN);
    sideband_cuts = sideband_cut_watch::type_id::create("sideband_cuts", this);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    cut_message_catcher catcher =
        cut_message_catcher::type_id::create("catcher");
    super.connect_phase(phase);
    env.sideband.packet_port.connect(sideband_cuts.analysis_export);
    catcher.watch = sideband_cuts;
    uvm_report_cb::add(null, catcher);
  endfunction

  // After a failed training, software keeps the remote in RESET for 5 ms and
  // not 4 ms. With equal times the dies could miss each other in every round
  protected virtual task bring_up_link();
    process watch;
    failures_seen = 0;
    fork
      begin
        watch = process::self();
        forever begin
          @(env.training_retries.has_failed);
          failures_seen++;
          react_to_failure();
        end
      end
    join_none
    super.bring_up_link();
    if (watch != null) watch.kill();
    set_remote_reset(cfg.reset_minimum());
  endtask

  protected virtual function void react_to_failure();
    set_remote_reset(cfg.reset_minimum() * LONGER_RESET_PERCENT / PERCENT);
  endfunction

  protected function void set_remote_reset(int unsigned clocks_in_reset);
    env.remote.set_time_limits(
        cfg.state_timeout * logical_phy_config::CLOCK_PERIOD,
        clocks_in_reset * logical_phy_config::CLOCK_PERIOD);
  endfunction

  virtual task run_stimulus();
    super.run_stimulus();
    repeat (EPISODES) begin
      training_state_e state = draw_state();
      bit with_remote = $urandom_range(1);
      fork
        begin
          fork
            reach(state);
            wait (env.remote.status.state == state);
          join_any
          wait (env.remote.status.state == state);
          #($urandom_range(PAUSE_NS_MOST) * 1ns);
          reset_dies(with_remote);
          wait fork;
        end
      join
      if ($urandom_range(1)) start_training();
      bring_up_link();
      exchange_data();
    end
  endtask

  local task reach(training_state_e state);
    if (state == StateActive) return;
    if (state == StatePhyRetrain) begin
      env.remote.request_retrain();
      return;
    end
    end_link();
    if (state != StateReset) request_active();
  endtask

  // This recalibration is interrupted, so its result isn't checked
  protected task request_active();
    rdi_state_sequence active = rdi_state_sequence::type_id::create("active");
    active.goal = RequestActive;
    active.start(env.adapter.sequencer);
  endtask

  protected task reset_dies(bit with_remote);
    int unsigned apart = $urandom_range(APART_NS_MOST);
    bit is_first = $urandom_range(1);

    // Selected state may have ended already
    with_remote |= env.remote.status.state inside {StateLinkInit, StateActive};
    `uvm_info("domain_reset", $sformatf("in %s%s",
        env.remote.status.state.name(), with_remote ? " of both" : ""), UVM_LOW)
    resets.sample(training_state_e'(control_vif.training_step), with_remote);
    fork
      begin
        if (with_remote && !is_first) #(apart * 1ns);
        sideband_cuts.cuts[SidebandDirectionToRemote] = 1;
        testbench_clock_vif.apply_reset($urandom_range(RESET_CLOCKS_MOST,
                                          RESET_CLOCKS_LEAST));
      end
      if (with_remote) begin
        if (is_first) #(apart * 1ns);
        env.remote.power.cut_now();
        sideband_cuts.cuts[SidebandDirectionFromRemote] = 1;
      end
    join
  endtask

  local function training_state_e draw_state();
    if (states_left.size() == 0) begin
      states_left = '{StateReset, StateSbInit, StateMbInitParam, StateMbInitCal,
          StateMbInitRepairClk, StateMbInitRepairVal, StateMbInitReversalMb,
          StateMbInitRepairMb, StateMbTrainValVref, StateMbTrainDataVref,
          StateMbTrainSpeedIdle, StateMbTrainTxSelfCal, StateMbTrainRxClkCal,
          StateMbTrainValTrainCenter, StateMbTrainValTrainVref,
          StateMbTrainDataTrainCenter1, StateMbTrainDataTrainVref, StateMbTrainRxDeskew,
          StateMbTrainDataTrainCenter2, StateMbTrainLinkSpeed, StateLinkInit, StateActive,
          StatePhyRetrain};
      states_left.shuffle();
    end
    return states_left.pop_front();
  endfunction
endclass
