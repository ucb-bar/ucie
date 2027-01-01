// Link whose width software reduced goes down, and the next training is ended
// directly after its start. The local Adapter requests LinkError, LinkReset or
// Disabled at that time, around the cycle in which the design enters SBINIT.
// The width of the old link must not be visible then, which
// first_width_reported checks, and the following link has its full width
class given_up_start_test extends software_repair_test;
  localparam int unsigned EPISODES = 8;
  localparam logic [3:0] SBINIT_CODE = 1;

  // Exceeds the duration of every path, in cycles
  localparam int unsigned LONGEST_WAY = 4000;

  // Trainings this short were ended at their start
  localparam int unsigned FIRST_CLOCKS = 4;

  typedef enum int {StartAbandonedByLinkError, StartAbandonedByLinkReset,
      StartAbandonedByDisabled} start_abandoned_by_e;

  // Number of cycles from Start to the request. A request that was too early
  // prevented the training, and one that was too late allowed a complete
  // SBINIT. So the test converges with each episode, without a value of the
  // design
  localparam int unsigned FIRST_STEP = 16;
  local int request_at;
  local int unsigned step = FIRST_STEP;

  local int unsigned clocks_in_sbinit;
  local int unsigned abandoned_early;

  `uvm_component_utils(given_up_start_test)

  covergroup given_up with function sample(start_abandoned_by_e way, int unsigned clocks);
    option.per_instance = 1;
    option.comment = "trainings abandoned at the start of SBINIT";
    asked: coverpoint way;
    lasted: coverpoint clocks {
      bins never_began = {0};
      bins first_clock = {1};
      bins next_ones = {[2:FIRST_CLOCKS]};
      bins later = {[FIRST_CLOCKS+1:$]};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    given_up = new();
  endfunction

  // x8 module has fewer widths to lose
  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.is_x8 = 0;
    cfg.remote.is_x8 = 0;

    // Only Start begins a training, so the start time is known
    cfg.remote.starts_training = 0;
    cfg.may_fail_trainings = 1;
  endfunction

  virtual task run_stimulus();
    start_abandoned_by_e way = start_abandoned_by_e'($get_initial_random_seed() % 3);
    testbench_clock_vif.apply_reset();
    fork
      begin
        fork
          clear_busy();
        join_none
        start_training();
        repeat (EPISODES) abandon_start(way);
        bring_up_link();
        predict_link();
        check_link();
        exchange_data();
        disable fork;
      end
    join
  endtask

  local task abandon_start(start_abandoned_by_e way);
    int unsigned lane = $urandom_range(cfg.module_lanes() - 1);
    bring_up_link();
    predict_link();
    check_link();
    @(control_vif.cb);
    request_repair(lane);
    retrain_for(lane, .remote_may_join(0));
    end_link();
    leave_to_reset();
    repeat (control_vif.reset_minimum) @(control_vif.cb);
    fork
      count_sbinit();
      begin
        repeat (request_at < 0 ? -request_at : 0) @(control_vif.cb);
        start_training();
      end
      begin
        repeat (request_at > 0 ? request_at : 0) @(control_vif.cb);
        start_request_of(way);
      end
    join
    given_up.sample(way, clocks_in_sbinit);
    abandoned_early += clocks_in_sbinit inside {[1:FIRST_CLOCKS]};
    `uvm_info("start_abandoned", $sformatf(
        "%s, requested %0d clocks after Start, %0d in SBINIT", way.name(),
        request_at, clocks_in_sbinit), UVM_LOW)
    advance_message();
    wait (env.remote.status.state == StateReset);
  endtask

  local function void advance_message();
    if (clocks_in_sbinit == 0) request_at += step;
    else if (clocks_in_sbinit <= FIRST_CLOCKS)
      request_at -= clocks_in_sbinit - 1;
    else request_at -= step;
    if (step > 1) step /= 2;
  endfunction

  local task start_request_of(start_abandoned_by_e way);
    rdi_state_sequence change = rdi_state_sequence::type_id::create("change");
    change.goal = way == StartAbandonedByDisabled ? RequestDisabled : RequestLinkReset;
    if (way == StartAbandonedByLinkError) take_link_down();
    else change.start(env.adapter.sequencer);
  endtask

  // From Start on, up to the end of the training
  local task count_sbinit();
    int unsigned clocks_waited;
    clocks_in_sbinit = 0;
    while (control_vif.starts_training !== 1) @(control_vif.cb);
    while (control_vif.cb.link_state !== SBINIT_CODE) begin
      if (clocks_waited == LONGEST_WAY) return;
      clocks_waited++;
      @(control_vif.cb);
    end
    while (control_vif.cb.link_state === SBINIT_CODE) begin
      clocks_in_sbinit++;
      @(control_vif.cb);
    end
  endtask

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("abandoned_too_early", $sformatf(
        "%0d of %0d trainings in their first clocks", abandoned_early, EPISODES),
        UVM_LOW)
  endfunction
endclass
