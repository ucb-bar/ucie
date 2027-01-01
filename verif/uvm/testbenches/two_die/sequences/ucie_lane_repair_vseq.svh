// Software requests a Lane repair or a Lane fault on a link that is up, and
// then retrains it. The dies have to agree on the path that the spec defines
// for the two requests, and come back on the remaining Lanes.
class ucie_lane_repair_vseq extends ucie_link_vseq;
  localparam int HALF       = UCIE_LANES / 2;
  localparam int QUARTER    = UCIE_LANES / 4;
  localparam int SOME_WORDS = 64;

  // Message of a die after the check of the speed found a bad Lane
  localparam string   FAILED    = "MBTRAIN.LINKSPEED error req";
  localparam realtime LOOK_TIME = 10ns;

  // Cycles of the 800 MHz clock in place of the 8 ms, for the die without a
  // remote
  localparam int      ALONE_CYCLES = 8000;
  localparam realtime ALONE_LIMIT  = 100us + 1.5 * ALONE_CYCLES * CYCLE;

  `uvm_object_utils(ucie_lane_repair_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    fork
      start_memories();
    join_none
    bring_up_and_check();
    if (!links_up()) return;
    judge_width_here();
    num_words = SOME_WORDS;
    if (cfg.wants_only("kept")) begin
      keep_request();
      return;
    end
    if (runs("repair")) repair_one();
    if (runs("both"))   repair_both();

    // Last two cases need a lower rate to step down to
    if (cfg.rate == Rate4) return;
    if (runs("cannot")) repair_twice();
    if (runs("stuck"))  make_stuck();
  endtask

  local task repair_one();
    int            die             = $urandom_range(NUM_DIES - 1);
    int            lane            = $urandom_range(UCIE_LANES - 1);
    lanes_t        used [NUM_DIES] = '{default: half_without(lane)};
    retrain_code_e says [NUM_DIES] = '{default: RetrainCodeNothing};
    says[die] = RetrainCodeUseRepair;
    ask(die, lane, 0);
    retrain("a repair on one die", says, RetrainCodeUseRepair);
    check_link("a repair on one die", used, cfg.rate);
    start_over();
  endtask

  // No retrain has processed the request yet. Neither a reset of the controller
  // nor a failed first training may therefore clear it, and a first training
  // must not carry it out. The next retrain has to do this.
  local task keep_request();
    int            die              = $urandom_range(NUM_DIES - 1);
    int            lane             = $urandom_range(UCIE_LANES - 1);
    lanes_t        used  [NUM_DIES] = '{default: half_without(lane)};
    lanes_t        whole [NUM_DIES] = '{default: half_without(0) | half_without(HALF)};
    bit            waits [NUM_DIES] = '{default: 0};
    retrain_code_e says  [NUM_DIES] = '{default: RetrainCodeNothing};
    says[die]  = RetrainCodeUseRepair;
    waits[die] = 1;
    ask(die, lane, 0);
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 1;
    start_on(die, ucie_hold_reset_seq::type_id::create("hold"));
    check_waits(die, "in the reset of its Controller");
    start_on(NUM_DIES - 1 - die, ucie_hold_reset_seq::type_id::create("far"));
    train_alone(die);
    check_waits(die, "after a first training without its remote");
    hold_in_reset();
    train_links(1);
    check_rate();
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 0;
    check_link("a request that is still pending", whole, cfg.rate, waits);
    retrain("a repair kept over a reset", says, RetrainCodeUseRepair);
    check_link("a repair kept over a reset", used, cfg.rate);
    start_over();
  endtask

  // Remote stays in reset, so the first training times out
  local task train_alone(int die);
    realtime start;
    start_on(die, ucie_leave_reset_seq::type_id::create("leave"));
    set_training_time(die, ALONE_CYCLES);
    start_on(die, ucie_start_seq::type_id::create("start"));
    start = $realtime;
    while (rdi_state(die) != FdiStateLinkError &&
           $realtime - start < ALONE_LIMIT) #(LOOK_TIME);
    #(DOWN_REST);
    check_states(die, FdiStateLinkError);
    restore_training_time(die);
  endtask

  local task check_waits(int die, string when_so);
    ucie_link_busy_seq busy = ucie_link_busy_seq::type_id::create("busy");
    start_on(die, busy);
    if (busy.value != 1)
      `uvm_error("link_test_kept", $sformatf(
        "expected busy at 1 on %s %s, as no retrain has tried the request yet",
        ucie_env_cfg::die_name(die), when_so))
  endtask

  // Each direction drops the half that its own sender reports
  local task repair_both();
    int     low = $urandom_range(NUM_DIES - 1);
    lanes_t used [NUM_DIES];
    foreach (used[i]) begin
      int lane = $urandom_range(HALF - 1) + (i == low ? 0 : HALF);
      used[i]  = half_without(lane);
      ask(i, lane, 0);
    end
    retrain("repairs on both dies", '{default: RetrainCodeUseRepair}, RetrainCodeUseRepair);
    check_link("repairs on both dies", used, cfg.rate);
    start_over();
  endtask

  // Spec doesn't define which end of the wire gets the fault, but the next
  // check of the speed has to find it. The Lane is in the half that remains in
  // use after a first repair, as a fault on an unused Lane would have no
  // effect.
  local task make_stuck();
    int      die             = $urandom_range(NUM_DIES - 1);
    int      lane            = $urandom_range(UCIE_LANES - 1);
    int      other           = (lane + HALF) % UCIE_LANES;
    lanes_t  used [NUM_DIES] = '{default: half_without(lane)};
    realtime start;
    ask(die, lane, 0);
    serve_both();
    check_link("a first repair", used, cfg.rate);
    ask(die, other, 1);
    start = $realtime;

    // If a Lane stays stuck no rate can pass, so the link may stay down
    foreach (cfg.log[i]) begin
      p_sequencer.m_down_checker[i].link_error_ok = 1;
      cfg.log[i].stuck                            = 1 << other;
    end
    fork begin
      fork
        serve_both();
        forever begin
          #(LOOK_TIME);
          foreach (cfg.log[i])
            if (cfg.log[i].state() == LtsmStateTrainError) cfg.log[i].taken_down = 1;
        end
      join_any
      disable fork;
    end join
    foreach (cfg.log[i]) begin
      p_sequencer.m_down_checker[i].link_error_ok = 0;
      cfg.log[i].stuck                            = '0;
    end
    if (!cfg.log[0].sent_since(FAILED, start) &&
        !cfg.log[1].sent_since(FAILED, start))
      `uvm_error("stuck_lane", $sformatf(
        "expected the speed check to fail on Lane %0d, stuck on %s, actual none",
        other, ucie_env_cfg::die_name(die)))
    start_over();
  endtask

  // Second Lane is in the remaining half, so only a lower rate can help
  local task repair_twice();
    int            die             = $urandom_range(NUM_DIES - 1);
    int            lane            = $urandom_range(UCIE_LANES - 1);
    int            other           = (lane + HALF) % UCIE_LANES;
    lanes_t        used [NUM_DIES] = '{default: half_without(lane)};
    retrain_code_e says [NUM_DIES] = '{default: RetrainCodeNothing};
    ask(die, lane, 0);
    serve_both();
    check_link("a first repair", used, cfg.rate);
    says[die] = RetrainCodeSlowDown;
    ask(die, other, 0);
    retrain("a repair that can't be", says, RetrainCodeSlowDown);
    check_link("a repair that can't be", used, cfg.rate.prev());
    start_over();
  endtask

  // Die of 8 Lanes has halves of 4 Lanes
  protected function lanes_t half_without(int lane);
    if (cfg.narrow[0] || cfg.narrow[1])
      return lane < QUARTER ? lanes_of(LaneMapLanes4To7) : lanes_of(LaneMapLanes0To3);
    return lane < HALF ? lanes_of(LaneMapLanes8To15) : lanes_of(LaneMapLanes0To7);
  endfunction

  protected task ask(int die, int lane, bit stuck);
    ucie_lane_repair_seq seq = ucie_lane_repair_seq::type_id::create("seq");
    seq.lane  = lane;
    seq.stuck = stuck;
    `uvm_info("link_test", $sformatf("Lane %0d on %s, stuck %b", lane,
      ucie_env_cfg::die_name(die), stuck), UVM_LOW)
    start_on(die, seq);
  endtask

  protected task serve_both();
    int asks = $urandom_range(NUM_DIES - 1);
    foreach (cfg.log[i]) begin
      cfg.log[i].retrain_asked.delete();
      cfg.log[i].retrain_agreed.delete();
    end
    fork
      serve_retrain(0, ucie_retrain_seq::type_id::create("redo"), asks == 0);
      serve_retrain(1, ucie_retrain_seq::type_id::create("redo"), asks == 1);
    join
  endtask

  // Each die reports its own software's request and both agree on one path
  protected task retrain(
    string description, retrain_code_e says [NUM_DIES], retrain_code_e agreed
  );
    serve_both();
    foreach (cfg.log[i]) begin
      check_code({description, ", requested"}, i, says[i], cfg.log[i].retrain_asked);
      check_code({description, ", agreed"}, i, agreed, cfg.log[i].retrain_agreed);
    end
  endtask

  // Register of a die shows the Lanes that its remote sends on
  protected task check_link(
    string description, lanes_t used [NUM_DIES], rate_e rate,
    bit waits [NUM_DIES] = '{default: 0}
  );
    if (!check_link_up({"after ", description})) return;
    for (int die = 0; die < NUM_DIES; die++) begin
      ucie_width_seq     width = ucie_width_seq::type_id::create("width");
      ucie_link_busy_seq busy  = ucie_link_busy_seq::type_id::create("busy");

      // Codes of the register start at 4 Lanes
      int lanes = $countones(used[die]);
      int code  = $clog2(lanes / QUARTER);
      start_on(die, width);
      start_on(die, busy);
      if (width.width_code != code ||
          width.lane_map != used[NUM_DIES - 1 - die])
        `uvm_error("link_test_map", $sformatf(
          "expected %0d Lanes and map 0x%0h on %s after %s, got code %0d and 0x%0h",
          lanes, used[NUM_DIES - 1 - die], ucie_env_cfg::die_name(die), description,
          width.width_code, width.lane_map))
      if (busy.value != waits[die])
        `uvm_error("link_test_busy_value", $sformatf(
          "expected busy at %b on %s after %s, it reads %b", waits[die],
          ucie_env_cfg::die_name(die), description, busy.value[0]))
      if (cfg.log[die].link_rate_gts != rate_gts(rate))
        `uvm_error("link_test_rate", $sformatf(
          "expected %0d GT/s on %s after %s, actual %0d", rate_gts(rate),
          ucie_env_cfg::die_name(die), description, cfg.log[die].link_rate_gts))
    end
    send_traffic();
    send_words();
  endtask

  // New training restores the whole width and the rate
  protected virtual task start_over();
    for (int die = 0; die < NUM_DIES; die++) begin
      ucie_lane_repair_seq seq =
        ucie_lane_repair_seq::type_id::create("seq");
      seq.clear = 1;
      start_on(die, seq);
    end
    hold_in_reset();
    train_links(1);
    check_rate();
    if (links_up()) send_traffic();
  endtask
endclass
