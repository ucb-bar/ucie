// So many Lanes fail that no width is left, in one direction or in both. This
// can't be repaired, so the training ends with the handshake as soon as the die
// detects it, and not by its timeout. Once the Lanes work again the link comes
// up
class no_width_test extends width_test;
  // Maximum time from the first test to the end, far below the time limit of
  // the state
  localparam realtime LONGEST_REPAIRMB = 12us;

  localparam int unsigned DEAD_WAYS = 3;

  local bit [1:0] is_lane_failed;

  // 1 if only the design detects that no width is left, so that no other side
  // ends the training
  static bit ends_alone;

  `uvm_component_utils(no_width_test)

  covergroup dead_links with function sample(bit [1:0] failed_sides, bit x8);
    option.per_instance = 1;
    option.comment = "MBI-RMB-07, no width left";
    from_us_to_us: coverpoint failed_sides {bins failed_directions[] = {[1:3]};}
    module_is_x8: coverpoint x8;
    both: cross from_us_to_us, module_is_x8;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    dead_links = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.may_fail_trainings = 1;
    {cfg.is_x8, cfg.remote.is_x8} = seed() / DEAD_WAYS % 2 == 0 ? 2'b00 :
                                    2'($urandom_range(3, 1));
  endfunction

  // Seed selects these, and six consecutive seeds cover all combinations
  local function int unsigned seed();
    return $get_initial_random_seed();
  endfunction

  protected virtual function void choose_failing_lanes();
    is_lane_failed = 2'(seed() % DEAD_WAYS + 1);
    if (is_lane_failed[0]) local_failing_lanes = draw_too_many();
    if (is_lane_failed[1]) remote_failing = draw_too_many();
    ends_alone = is_lane_failed == 2'b10;
    dead_links.sample(is_lane_failed, is_x8());
  endfunction

  // Some Lanes fail in each half, but most of them work, because the order of
  // the Lanes is detected first
  local function lane_set_t draw_too_many();
    lane_set_t lanes;
    do lanes = $urandom() & lanes_of(full_map());
    while ($countones(lanes) >= module_lanes() / 2 ||
           map_of_working_lanes(~lanes, full_map(), is_x8()) != LaneMapNone);
    return lanes;
  endfunction

  // Final link has all Lanes again
  protected virtual function void predict_link();
    local_failing_lanes = '0;
    remote_failing = '0;
    super.predict_link();
  endfunction

  virtual task run_stimulus();
    fork
      repair_after_end();
    join_none
    super.run_stimulus();
    if (env.training_ends.trainings_failed != 1)
      `uvm_error("no_width_ends_training", $sformatf(
          "expected one training to end because no width is left, actual %0d",
          env.training_ends.trainings_failed))
  endtask

  local task repair_after_end();
    realtime waited;
    wait (env.remote.status.state == StateMbInitRepairMb);
    waited = $realtime;
    wait (env.remote.status.state != StateMbInitRepairMb);
    waited = $realtime - waited;
    if (!(env.remote.status.state inside {StateTrainError, StateReset}))
      `uvm_error("no_width_ends_training", $sformatf(
          "expected TRAINERROR after REPAIRMB, actual %s",
          env.remote.status.state.name()))
    if (waited > LONGEST_REPAIRMB)
      `uvm_error("no_width_ends_training", $sformatf(
          "expected the end within %0t, actual %0t", LONGEST_REPAIRMB, waited))
    `uvm_info("no_width_available", $sformatf("dead 0b%02b, over after %0t", is_lane_failed,
                                    waited), UVM_LOW)
    repair(env.to_remote.faults);
    repair(env.from_remote.faults);
    wait (env.training_ends.trainings_failed > 0);
    env.training_ends.may_fail_trainings = 0;
  endtask

  local function void repair(channel_faults faults);
    faults.broken = '0;
    faults.stuck_low = '0;
    faults.stuck_high = '0;
  endfunction
endclass
