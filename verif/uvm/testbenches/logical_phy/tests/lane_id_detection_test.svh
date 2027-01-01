// Lane is good after 16 consecutive iterations of its ID, for each alignment
// of the first one to the Receiver word. With 15 iterations it is bad
class lane_id_detection_test extends link_up_test;
  localparam int unsigned SHORT_TIMEOUT = 16000;
  localparam int unsigned ENOUGH = pattern_judge::ITERATIONS_TO_DETECT;
  localparam int unsigned IDLE_UI_MOST = 200;

  // Good iterations are surrounded by wrong ones, or the remote sends only
  // the good ones as one burst
  typedef enum int {DetectionCaseReversalMb, DetectionCaseRepairMb,
      DetectionCaseSingleBurst} detection_case_e;

  local int unsigned place;
  local detection_case_e way;
  local int unsigned iterations;
  local int unsigned lanes_spoiled;

  `uvm_component_utils(lane_id_detection_test)

  covergroup detections;
    option.per_instance = 1;
    option.comment = "MBI-REV, MBI-RMB iterations that a Lane needs";
    start_place: coverpoint place {bins place[] = {[0:WORD_UI-1]};}
    in_a_row: coverpoint iterations {bins count[] = {ENOUGH - 1, ENOUGH};}
    sent: coverpoint way;
    lanes: coverpoint lanes_spoiled {
      bins one = {1};
      bins some = {[2:DATA_LANES-1]};
      bins all = {DATA_LANES};
    }
    everywhere: cross start_place, in_a_row, sent;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    detections = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.state_timeout = SHORT_TIMEOUT;
    cfg.may_fail_trainings = 1;
    cfg.post_randomize();
  endfunction

  virtual task run_stimulus();
    int unsigned offset = $urandom_range(way.num() - 1);
    testbench_clock_vif.apply_reset();
    for (place = 0; place < WORD_UI; place++) begin
      cfg.phy.start_place = place;
      way = detection_case_e'((place + offset) % way.num());
      if (way == DetectionCaseReversalMb && $urandom_range(1)) try_minority();
      else try_all_lanes();
      end_link();
    end
    cfg.remote.clean_iterations = 0;
    cfg.remote.debug_settings = null;
    bring_up_link();
    exchange_data();
  endtask

  // Training continues without the Lanes that aren't detected
  local task try_minority();

    // The most bad Lanes in REVERSALMB for which the others still determine
    // the order
    send_in_a_row(ENOUGH - 1, draw_lanes(cfg.module_lanes() / 2 - 1));
    bring_up(0);
    end_link();
    send_in_a_row(ENOUGH, lanes_with_enough());
    bring_up(0);
  endtask

  // Training fails without any good Lane, and the next one succeeds
  local task try_all_lanes();
    send_in_a_row(ENOUGH - 1, '1);
    bring_up(1);
  endtask

  local task bring_up(int unsigned failures);
    int unsigned ended_before = env.training_ends.links_ended;
    int unsigned failed;
    fork
      begin
        fork
          forever begin
            @(env.training_ends.links_ended);
            send_in_a_row(ENOUGH, lanes_with_enough());
          end
          bring_up_link();
        join_any
        disable fork;
      end
    join
    failed = env.training_ends.links_ended - ended_before;
    if (failed != failures)
      `uvm_error("detected_in_time", $sformatf(
          "%s from place %0d, expected %0d failed trainings, actual %0d",
          way.name(), place, failures, failed))
  endtask

  // Which Lanes have wrong iterations around the good ones
  protected virtual function lane_set_t lanes_with_enough();
    return draw_lanes(cfg.module_lanes() - 1);
  endfunction

  local function lane_set_t draw_lanes(int unsigned most);
    lane_set_t lanes;
    int unsigned count = $urandom_range(1) ? 1 : $urandom_range(most, 1);
    if (!std::randomize(lanes) with {
          $countones(lanes) == count;
          lanes >> cfg.module_lanes() == 0;})
      `uvm_fatal("randomize_failed", "lanes")
    return lanes;
  endfunction

  local function void send_in_a_row(int unsigned count, lane_set_t lanes);
    pattern_settings burst;
    iterations = count;
    if (way == DetectionCaseSingleBurst) lanes = '1;
    lanes_spoiled = $countones(lanes);
    cfg.remote.clean_iterations = count;
    cfg.remote.spoiled_lanes = lanes;
    cfg.remote.detection_state = way == DetectionCaseReversalMb ? StateMbInitReversalMb :
                                                        StateMbInitRepairMb;
    cfg.remote.debug_settings = null;
    detections.sample();
    if (way != DetectionCaseSingleBurst) return;
    burst = pattern_settings::type_id::create("burst");
    burst.kind = PatternKindLaneId;
    burst.is_burst_mode = 1;
    burst.burst_ui = 16'(count * pattern_settings::LANE_ID_BITS);
    burst.idle_ui = 16'($urandom_range(IDLE_UI_MOST, WORD_UI));
    cfg.remote.debug_settings = burst;
  endfunction
endclass
