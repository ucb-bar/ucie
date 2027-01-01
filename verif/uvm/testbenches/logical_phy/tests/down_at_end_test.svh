// Adapter that reacts late to the fall of pl_stallreq. RDI keeps its state
// until lp_stallack is low again
class held_stall_driver extends slow_stall_driver;
  bit holds_stall;

  `uvm_component_utils(held_stall_driver)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void step_data_engines();
    if (holds_stall && now.lp_stallack) now.pl_stallreq = 1;
    super.step_data_engines();
  endfunction
endclass

// RDI enters LinkReset or Disabled in about the cycle in which MBTRAIN ends. In
// a Retrain the local Adapter selects the cycle, because RDI waits for its
// lp_stallack. In the first training of a link both transitions follow a packet
// of the remote, so the two packets arrive directly after each other, in either
// order
class down_at_end_test extends link_up_test;
  localparam int unsigned SHORT_TIMEOUT = 48000;
  localparam int unsigned EPISODES = 12;
  localparam int unsigned RETRAINS_PER_LINK = 3;
  localparam realtime FailedLaneClock = logical_phy_config::CLOCK_PERIOD;
  localparam realtime LINE_IS_FREE = 200ns;
  localparam realtime REQUEST_IS_HEARD = 400ns;

  // Time from the start of the remote's last request to the end of MBTRAIN,
  // minus the delay of lp_stallack through RDI
  localparam realtime MEETS_AFTER = 77.5ns;
  localparam int unsigned OFFSETS = 12;
  localparam int unsigned EDGE = 4;

  localparam logic [3:0] MBTRAIN_CODE = 3;
  localparam logic [3:0] LINKINIT_CODE = 4;

  typedef enum int {TrainingKindInitial, TrainingKindRetrain} training_kind_e;
  typedef enum int {DownReqDuringTraining, DownReqSameClock, DownReqJustAfter,
      DownReqWellAfter} down_req_moment_e;

  local exit_watch watch;
  local held_stall_driver driver;

  `uvm_component_utils(down_at_end_test)

  covergroup ends with function sample(training_kind_e training, bit is_disabled,
                                       down_req_moment_e moment);
    option.per_instance = 1;
    option.comment = "RDI-PIN-06, RDI down as MBTRAIN ends";
    kind: coverpoint training;
    state: coverpoint is_disabled;
    met: coverpoint moment iff (training == TrainingKindRetrain);
    kinds: cross kind, state;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ends = new();
  endfunction

  // Remote responds without delay, so that only the test shifts its packets
  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.state_timeout = SHORT_TIMEOUT;
    cfg.may_fail_trainings = 1;
    cfg.post_randomize();
    cfg.sideband.response_delay.set_range(0, 0);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    rdi_adapter_driver::type_id::set_inst_override(
        held_stall_driver::get_type(), "env.adapter.driver", this);
    super.build_phase(phase);
    watch = exit_watch::type_id::create("watch", this);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.adapter.event_port.connect(watch.event_imp);
    env.sideband.packet_port.connect(watch.packet_imp);
    if (!$cast(driver, env.adapter.driver))
      `uvm_fatal("driver_state", "the local Adapter has a different driver")
  endfunction

  virtual task run_stimulus();
    super.run_stimulus();
    for (int unsigned i = 0; i < EPISODES; i++) begin
      bit is_disabled = $urandom_range(1);
      if (i % (RETRAINS_PER_LINK + 1) == 0) end_first_training(is_disabled);
      else end_retrain(is_disabled);
      bring_up_link();
      exchange_data();
    end
  endtask

  // Remote requested the exit long before, and RDI waits only for the end
  // of the stall handshake of the local Adapter
  local task end_retrain(bit is_disabled);
    realtime offset = $urandom_range(OFFSETS) * FailedLaneClock;
    driver.stall_delay.set_range(0, 0);
    driver.holds_stall = 1;
    env.remote.status.holds_done_request = 1;
    request_local_retrain();
    await_last_answer();
    env.remote.rdi.request_state(exit_request(is_disabled));
    #(REQUEST_IS_HEARD);
    fork
      watch_end(TrainingKindRetrain, is_disabled);
      env.remote.status.holds_done_request = 0;
      begin
        #(MEETS_AFTER + offset);
        driver.holds_stall = 0;
      end
    join
    wait (env.remote.status.state == StateReset);
    driver.answer_as_usual();
  endtask

  local task end_first_training(bit is_disabled);
    bit is_requested_by_local = $urandom_range(1);
    bit starts_first = $urandom_range(1);
    end_link();
    leave_to_reset();
    env.remote.status.holds_done_request = 1;
    env.remote.rdi.holds_exit_answer = 1;
    start_training();
    await_last_answer();
    fork
      watch_end(TrainingKindInitial, is_disabled);
      if (is_requested_by_local) start_exit_request(is_disabled);
      begin
        #(REQUEST_IS_HEARD);
        if (!starts_first) env.remote.status.holds_done_request = 0;
        #(FailedLaneClock);
        if (is_requested_by_local) env.remote.rdi.holds_exit_answer = 0;
        else env.remote.rdi.request_state(exit_request(is_disabled));
        #(FailedLaneClock);
        env.remote.status.holds_done_request = 0;
      end
    join
    wait (env.remote.status.state == StateReset);
    env.remote.rdi.holds_exit_answer = 0;
  endtask

  // Remote has responded to the design's last request and only has its own
  // request pending
  local task await_last_answer();
    watch.start_over();
    while (!watch.was_asked(SidebandMsgMbTrainLinkSpeedDoneResp)) @(control_vif.cb);
    #(LINE_IS_FREE);
  endtask

  local static function sideband_msg_e exit_request(bit is_disabled);
    return is_disabled ? SidebandMsgLinkMgmtRdiReqDisable : SidebandMsgLinkMgmtRdiReqLinkReset;
  endfunction

  local task start_exit_request(bit is_disabled);
    rdi_state_sequence change = rdi_state_sequence::type_id::create("change");
    change.goal = is_disabled ? RequestDisabled : RequestLinkReset;
    change.start(env.adapter.sequencer);
  endtask

  local task watch_end(training_kind_e training, bit is_disabled);
    logic [3:0] wanted = is_disabled ? StatusDisabled : StatusLinkReset;
    int unsigned clocks_in_linkinit = 0;
    down_req_moment_e moment;
    forever begin
      @(control_vif.cb);
      if (control_vif.link_state === LINKINIT_CODE) clocks_in_linkinit++;
      if (rdi_vif.pl_state_sts === wanted) break;
    end
    case (clocks_in_linkinit) inside
      0:        moment = DownReqDuringTraining;
      1:        moment = DownReqSameClock;
      [2:EDGE]: moment = DownReqJustAfter;
      default:  moment = DownReqWellAfter;
    endcase
    ends.sample(training, is_disabled, moment);
    `uvm_info("link_down_at_end_of_training", $sformatf("%s, %s, %s, %0d clocks in LINKINIT",
        training.name(), is_disabled ? "Disabled" : "LinkReset", moment.name(),
        clocks_in_linkinit), UVM_LOW)
    if (moment == DownReqDuringTraining) expect_no_linkinit(wanted);
  endtask

  // Training was ended, so LINKINIT must not follow
  local task expect_no_linkinit(logic [3:0] status);
    while (control_vif.link_state === MBTRAIN_CODE) @(control_vif.cb);
    if (control_vif.link_state === LINKINIT_CODE)
      `uvm_error("no_linkinit_while_down", $sformatf(
          "expected the training to stop in %s, actual LINKINIT",
          state_status_e'(status)))
  endtask
endclass
