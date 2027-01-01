// LINKSPEED of a Retrain finds bad Lanes in one half of the design's
// Transmitter. Before the design requests the repair, the remote returns to
// PHYRETRAIN and requests its own. The design has to name the good half there,
// and the link comes up on it. The local software may name a Lane as well, one
// of the same half or one that an x8 module doesn't have
class chained_repair_test extends software_repair_test;
  typedef enum int {NamedLaneNone, NamedLaneInBadHalf, NamedLaneNotInUse} named_lane_e;

  local int unsigned bad_half;
  local named_lane_e naming;

  `uvm_component_utils(chained_repair_test)

  covergroup tested_halves with function sample(int unsigned half, bit is_x8,
                                                named_lane_e named);
    option.per_instance = 1;
    option.comment = "bad half that LINKSPEED found before a second PHYRETRAIN";
    bad: coverpoint half {bins halves[] = {0, 1};}
    module_is_x8: coverpoint is_x8;
    named_lane: coverpoint named;
    both: cross bad, module_is_x8;
    named_in: cross named_lane, bad, module_is_x8 {
      ignore_bins all_in_use = binsof(named_lane) intersect {NamedLaneNotInUse} &&
                               binsof(module_is_x8) intersect {0};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    tested_halves = new();
  endfunction

  // Twelve consecutive seeds cover both halves, both modules and each way to
  // name a Lane
  protected virtual function void adjust_config();
    int unsigned seed = $get_initial_random_seed();
    super.adjust_config();
    cfg.is_x8 = seed % 2;
    cfg.remote.is_x8 = 0;
    bad_half = seed / 2 % 2;
    naming = named_lane_e'(seed / 4 % 3);
    if (naming == NamedLaneNotInUse && !cfg.is_x8) naming = NamedLaneInBadHalf;
    cfg.remote.request_delay.set_range(0, 0);
  endfunction

  virtual task run_stimulus();
    testbench_clock_vif.apply_reset();
    fork
      begin
        fork
          clear_busy();
        join_none
        start_training();
        bring_up_link();
        predict_link();
        check_link();
        repair_behind_test();
        disable fork;
      end
    join
  endtask

  local task repair_behind_test();
    cfg.remote.chained_retrain_percent = PERCENT;
    env.remote.request_retrain();
    wait (env.remote.status.state == StatePhyRetrain);
    wait (env.remote.status.state == StateMbTrainRxClkCal);
    if (naming != NamedLaneNone) name_lane();
    wait (env.remote.status.state == StateMbTrainLinkSpeed);
    env.to_remote.faults.broken.data = draw_failing_lanes();
    cfg.remote.repair_percent = PERCENT;
    wait (env.remote.status.state == StatePhyRetrain);
    control_vif.cb.has_runtime_change <= 0;
    cfg.remote.chained_retrain_percent = 0;
    bring_up_link();
    cfg.remote.repair_percent = 0;
    if (env.lane_codes.codes_after_retest == 0)
      `uvm_error("tested_before_repair",
                 "expected a repair after a test and PHYRETRAIN, actual none")
    else tested_halves.sample(bad_half, is_x8(), naming);
    exchange_data();
  endtask

  // Too late for the first PHYRETRAIN, so it applies to the next one
  local task name_lane();
    @(control_vif.cb);
    control_vif.cb.has_runtime_change <= 1;
    request_repair(naming == NamedLaneNotInUse ?
                   $urandom_range(DATA_LANES - 1, HALF_LANES) :
                   first_bad() + $urandom_range(half_lanes() - 1));
  endtask

  // Complete half would leave no majority for the Lane reversal detection
  local function lane_set_t draw_failing_lanes();
    lane_set_t lanes = '0;
    repeat ($urandom_range(half_lanes() - 1, 1))
      lanes[first_bad() + $urandom_range(half_lanes() - 1)] = 1;
    return lanes;
  endfunction

  local function int unsigned half_lanes();
    return (is_x8() ? HALF_LANES : DATA_LANES) / 2;
  endfunction

  local function int unsigned first_bad();
    return bad_half * half_lanes();
  endfunction
endclass
