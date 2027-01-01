// Each clock Lane and Track is good after 16 consecutive iterations of the
// pattern, for each alignment of the first one to the words and regardless of
// the other Lanes. With 15 iterations the Lane is bad. The alignment is an
// assumption about the PHY, which has to deliver the pattern in words of which
// one begins with it
class clock_detection_test extends link_up_test;
  localparam int unsigned SHORT_TIMEOUT = 16000;
  localparam int unsigned EPISODES = 30;
  localparam int unsigned ENOUGH = pattern_judge::ITERATIONS_TO_DETECT;
  localparam int unsigned LANES = clock_lane_script::LANES;
  localparam int unsigned PLACES = clock_lane_script::PLACES;

  local clock_lane_script script;
  local int unsigned episodes;

  `uvm_component_utils(clock_detection_test)

  covergroup detections with function sample(
      int unsigned lane, int unsigned count, int unsigned place,
      clock_lane_script::clock_lane_condition_e first_other,
      clock_lane_script::clock_lane_condition_e second_other);
    option.per_instance = 1;
    option.comment = "MBI-RCLK iterations that a clock Lane or Track needs";
    judged: coverpoint lane {bins lanes[] = {[0:LANES-1]};}
    in_a_row: coverpoint count {bins count[] = {ENOUGH - 1, ENOUGH};}
    start_place: coverpoint place {bins places[] = {[0:PLACES-1]};}
    one: coverpoint first_other;
    other: coverpoint second_other;
    everywhere: cross judged, in_a_row, start_place;
    beside: cross judged, in_a_row, one, other;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    detections = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.state_timeout = SHORT_TIMEOUT;
    cfg.may_fail_trainings = 1;
    cfg.skips_clock_check = 0;

    // Mask selects data Lanes and has no effect on the other Lanes
    if ($get_initial_random_seed() % 2 == 0) cfg.masked_lanes = '1;
    cfg.post_randomize();
  endfunction

  // Training ends without one of the Lanes, and the next one has other
  // iterations. In the last one all three have just enough
  virtual task run_stimulus();
    testbench_clock_vif.apply_reset();
    draw_script();
    fork
      begin
        fork
          forever begin
            wait (env.remote.status.state == StateMbInitRepairClk);
            wait (env.remote.status.state != StateMbInitRepairClk);
            draw_script();
          end
        join_none
        start_training();
        bring_up_link();
        disable fork;
      end
    join
    if (episodes <= EPISODES)
      `uvm_error("link_error_episodes", $sformatf(
          "expected %0d trainings without a Lane, actual %0d", EPISODES,
          episodes - 1))
    cfg.phy.clock_script = null;
    exchange_data();
  endtask

  local function void draw_script();
    script = clock_lane_script::type_id::create("script");
    if (episodes >= EPISODES) draw_enough();
    else do draw_conditions(); while (is_all_detected());
    episodes++;
    foreach (script.condition[lane])
      if (script.condition[lane] == clock_lane_script::ClockLaneConditionInitiallyGood)
        detections.sample(lane, script.good_iterations[lane],
                          script.place(lane), script.condition[(lane+1)%LANES],
                          script.condition[(lane+2)%LANES]);
    `uvm_info("clock_lanes_summary", script.convert2string(), UVM_LOW)
    cfg.phy.clock_script = script;
  endfunction

  local function void draw_enough();
    foreach (script.condition[lane]) begin
      script.condition[lane] = clock_lane_script::ClockLaneConditionInitiallyGood;
      script.good_iterations[lane] = ENOUGH;
      script.draw_place(lane);
    end
  endfunction

  // Always one Lane with a count that matters
  local function void draw_conditions();
    int unsigned judged = $urandom_range(LANES - 1);
    foreach (script.condition[lane]) begin
      script.condition[lane] = lane == judged ?
          clock_lane_script::ClockLaneConditionInitiallyGood :
          clock_lane_script::clock_lane_condition_e'($urandom_range(
              clock_lane_script::ClockLaneConditionDead));
      script.good_iterations[lane] = $urandom_range(ENOUGH, ENOUGH - 1);
      script.draw_place(lane);
    end
  endfunction

  local function bit is_all_detected();
    foreach (script.condition[lane]) if (!script.is_detected(lane)) return 0;
    return 1;
  endfunction
endclass
