// Lane is good after 16 consecutive correct IDs at any position of its 128,
// and with 15 it is bad. Each Lane has separate good and wrong ones here, which
// determine the width. In the first test of REVERSALMB samples of an undriven
// Valid may precede the pattern, and only there may the design miss some of the
// first or last IDs
class lane_id_count_test extends link_up_test;
  localparam int unsigned SHORT_TIMEOUT = 16000;
  localparam int unsigned LINKS = 8;
  localparam int unsigned ENOUGH = lane_id_script::ENOUGH;
  localparam int unsigned IDS = lane_id_script::ITERATIONS;

  // Sufficient after a start that wasn't counted
  localparam int unsigned ENOUGH_ANYWHERE = 24;

  typedef enum int {LaneIdStepRepairMb, LaneIdStepFirstReversalMb,
      LaneIdStepSecondReversalMb} lane_id_step_e;

  local lane_id_script script;
  local lane_id_step_e where;
  local int unsigned lane;

  // In the last trainings of the run all Lanes are good
  local bit is_restored;

  `uvm_component_utils(lane_id_count_test)

  covergroup counts with function sample(lane_id_step_e where, int unsigned lane,
                                         int unsigned first,
                                         int unsigned good, int start_place,
                                         int unsigned lanes_drawn_to_fail);
    option.per_instance = 1;
    option.comment = "MBI-REV, MBI-RMB 16 IDs in a row among 128";
    test: coverpoint where;
    in_a_row: coverpoint good {
      bins too_few = {ENOUGH - 1};
      bins enough = {ENOUGH};
      bins more = {[ENOUGH+1:ENOUGH_ANYWHERE]};
    }
    struck: coverpoint lane {bins lanes[] = {[0:DATA_LANES-1]};}
    from: coverpoint first {
      bins first = {0};
      bins early = {[1:ENOUGH_ANYWHERE-ENOUGH]};
      bins middle = {[ENOUGH_ANYWHERE-ENOUGH+1:IDS-ENOUGH-1]};
      bins last = {[IDS-ENOUGH:IDS-ENOUGH+1]};
    }
    place: coverpoint start_place {bins places[] = {[0:WORD_UI-1]};}
    others: coverpoint lanes_drawn_to_fail {
      bins all_good = {0};
      bins some_failed = {[1:DATA_LANES-1]};
    }
    every_test: cross test, in_a_row, from {
      // Only the first test may miss some IDs
      ignore_bins strict = binsof(in_a_row.more) &&
                           !binsof(test) intersect {LaneIdStepFirstReversalMb};
    }
  endgroup

  covergroup fronts with function sample(leading_samples front);
    option.per_instance = 1;
    option.comment = "samples of an undriven Valid in front of REVERSALMB";
    noise: coverpoint front.noise iff (front.ui > 0);
    length: coverpoint front.ui {
      bins none = {0};
      bins part_of_group = {[1:GROUP_UI-1]};
      bins groups = {[GROUP_UI:WORD_UI-1]};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    counts = new();
    fronts = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.state_timeout = SHORT_TIMEOUT;
    cfg.may_fail_trainings = 1;
    cfg.post_randomize();
  endfunction

  // Training without an available width fails, and the local Adapter keeps
  // its request
  virtual task run_stimulus();
    env.from_remote.faults.is_reversed = $urandom_range(1);
    fork
      run_scripts();
    join_none
    super.run_stimulus();
    repeat (LINKS - 1) begin
      end_link();
      bring_up_link();
    end
    exchange_data();
  endtask

  local task run_scripts();
    forever begin
      draw_training();
      wait (env.remote.status.state == StateMbInitReversalMb);
      cfg.phy.front.is_armed = 1;
      wait (env.remote.status.state != StateMbInitReversalMb);
      fronts.sample(cfg.phy.front);
      if (env.remote.status.state != StateMbInitRepairMb) begin
        `uvm_error("lane_order_detected", {"expected a majority of Lanes, actual ",
            env.remote.status.state.name(), " after REVERSALMB"})
        continue;
      end
      wait (env.remote.status.state != StateMbInitRepairMb);
      counts.sample(where, lane, script.first_good[lane], script.good[lane],
                    cfg.phy.start_place,
                    $countones(script.failing_lanes() & ~(1 << lane)));
      judge_width();
    end
  endtask

  protected virtual function void restore_remote_lanes();
    super.restore_remote_lanes();
    is_restored = 1;
    draw_training();
  endfunction

  local function void draw_training();
    lane_set_t wrong_lanes;
    int unsigned count = $urandom_range(ENOUGH, ENOUGH - 1);
    where = $urandom_range(1) ? LaneIdStepRepairMb :
            env.from_remote.faults.is_reversed ? LaneIdStepSecondReversalMb :
                                                 LaneIdStepFirstReversalMb;
    if (where == LaneIdStepFirstReversalMb && $urandom_range(1))
      count = $urandom_range(ENOUGH_ANYWHERE, ENOUGH + 1);
    if (is_restored) count = ENOUGH;
    lane = $urandom_range(cfg.module_lanes() - 1);
    script = lane_id_script::type_id::create("script");
    wrong_lanes = draw_failing_lanes();
    foreach (wrong_lanes[i]) if (wrong_lanes[i]) script.set_lane(i, 0, 0);
    script.set_lane(lane, draw_first(count), count);
    cfg.phy.start_place = $urandom_range(WORD_UI - 1);
    cfg.phy.front = leading_samples::type_id::create("front");
    cfg.remote.id_script = script;
    cfg.remote.detection_state = where == LaneIdStepRepairMb ? StateMbInitRepairMb :
                                                        StateMbInitReversalMb;
    `uvm_info("lane_ids_summary", $sformatf(
        "%s, Lane %0d with %0d good IDs from %0d on, bad Lanes %04h, %s",
        where.name(), lane, count, script.first_good[lane],
        script.failing_lanes(), cfg.phy.front.noise.name()), UVM_LOW)
  endfunction

  local function int unsigned draw_first(int unsigned count);
    case ($urandom_range(5))
      0:       return 0;
      1:       return IDS - count;
      2:       return $urandom_range(ENOUGH_ANYWHERE - ENOUGH, 1);
      default: return $urandom_range(IDS - count);
    endcase
  endfunction

  local function lane_map_e map_of_half(bit is_upper);
    if (cfg.module_lanes() == DATA_LANES)
      return is_upper ? LaneMapUpperHalf : LaneMapLowerHalf;
    return is_upper ? LaneMapSecondQuarter : LaneMapLowerQuarter;
  endfunction

  // None, some of one half, or some anywhere. The other Lanes still determine
  // the Lane order in REVERSALMB
  local function lane_set_t draw_failing_lanes();
    lane_set_t among = lanes_of(map_of_half(0)) | lanes_of(map_of_half(1));
    lane_set_t wrong_lanes;
    if (is_restored || $urandom_range(2) == 0) return '0;
    if ($urandom_range(3) != 0)
      among = lanes_of(map_of_half($urandom_range(1)));
    if (!std::randomize(wrong_lanes) with {
          (wrong_lanes & ~among) == 0;
          $countones(wrong_lanes) inside {[1:cfg.module_lanes() / 2 - 2]};
        })
      `uvm_fatal("randomize_failed", "bad Lanes")
    return wrong_lanes;
  endfunction

  local function void judge_width();
    lane_set_t wrong_lanes = where == LaneIdStepRepairMb ? script.failing_lanes() : '0;
    lane_map_e whole = cfg.module_lanes() == DATA_LANES ? LaneMapAll :
                                                          LaneMapLowerHalf;
    lane_map_e lower = map_of_half(0);
    lane_map_e upper = map_of_half(1);
    lane_map_e wanted = wrong_lanes == 0                     ? whole :
                        (wrong_lanes & lanes_of(lower)) == 0 ? lower :
                        (wrong_lanes & lanes_of(upper)) == 0 ? upper :
                                                               LaneMapNone;
    bit continues = env.remote.status.state == StateMbTrainValVref;
    lane_map_e actual = continues ? env.remote.status.transmit_map : LaneMapNone;
    if (actual != wanted)
      `uvm_error("width_matches_lanes", $sformatf(
          "expected %s for bad Lanes %04h, actual %s", wanted.name(), wrong_lanes,
          actual.name()))
  endfunction
endclass
