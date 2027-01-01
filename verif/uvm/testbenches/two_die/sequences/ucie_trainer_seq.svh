// Starts training through the controller's registers and serves it until the
// link is up. A subclass defines software's action in each training step.
class ucie_trainer_seq extends ucie_sw_seq;
  // Reads of the result queue before a test counts as lost
  localparam int RESULT_POLLS = 4096;

  // Each result has a number, which wraps around at the largest one
  localparam int SEQ_BITS    = 4;
  localparam int SEQ_NUMBERS = 1 << SEQ_BITS;
  localparam ltsm_state_e AHEAD_OF_TESTS [] = '{
    LtsmStateSbinit, LtsmStateParam, LtsmStateCal, LtsmStateRepairClk, LtsmStateRepairVal,
    LtsmStateReversalMb,
    LtsmStateRepairMb
  };

  // Search ends once the edges of the eye are closer than this to the
  // tested points. Half a tap can be lost on either side of the middle.
  localparam int ROUNDING     = 2;

  // A shorter passing range doesn't count as a whole eye
  localparam int MIN_EYE      = 8;

  localparam string LINK_CTRL    = "raw_format_enable";
  localparam string PHY_CTRL     = "phy_cap_rsvd_2_0";
  localparam string TRAIN_CTRL   = "train_ctrl_finish";
  localparam string TRAIN_JOB    = "recal_rx_busy";
  localparam string RESULT       = "train_result_pass_vec";
  localparam string STATE_LOG    = "err_log0_state_n_m0";
  localparam string OLDEST_STATE = "err_log1_state_nm3_m0";
  localparam string CAL          = "cal_sw_done";

  // Clock phase of a test, as the job register codes it
  typedef enum logic [1:0] {
    ClockPhaseCenter = 2'd0,
    ClockPhaseLeft = 2'd1,
    ClockPhaseRight = 2'd2
  } clock_phase_e;

  // Kind of a job, as the job register codes it
  typedef enum bit {
    TrainingJobPointTest = 1'b0,
    TrainingJobEyeSweep = 1'b1
  } training_job_e;

  typedef struct {
    bit                      valid;
    bit                      remote;
    bit                      aggregate;
    logic [RESULT_LANES-1:0] lanes;
    logic [SEQ_BITS-1:0]     number;
  } test_result_t;

  // Rate to train at
  rate_e target_rate = Rate4;

  // Highest rate of this die, if it differs from the rate of the link
  bit    has_more;
  rate_e max_rate;

  // If clear, software only serves a training with another trigger
  bit    starts      = 1;

  // Position of the local clock and the eye in which it was last centered, as
  // positions on the phase line of the rate at that time
  protected phase_line line;

  // Rate of the clocks in the last sweep
  protected rate_e rate_now;
  protected int    position;
  protected bit    eye_known;
  protected int    eye_left;
  protected int    eye_center;
  protected int    eye_right;

  // Results of the last clock sweep and of the last test, Lane by Lane
  protected lane_sweep    sweep;
  protected test_result_t last_result;

  // Phases that failed in the last sweep at each edge select, by the reason
  // that the receiver's pins show, and the eye that results if the phases that
  // lost the first UI count as passed
  local bit                  lost_first;
  local int unsigned         lost_phases [2];
  local int unsigned         edge_phases [2];
  local int unsigned         unexplained [2];
  local lane_sweep::window_t kept_eye    [2];

  // Latest result of a test the remote started with the local clock
  protected test_result_t partner_result;

  // Software already ended the step in another way
  protected bit           left_step;

  // Results that were waiting when the job was written, and the expected number
  // of the job's own result, or -1 if no result has set it yet
  local int ahead;
  local int own_number = -1;

  // Fault left one result in the queue
  local bit               left_one;

  // Kind of job for tests of the local clock
  protected training_job_e         own_job = TrainingJobPointTest;

  `uvm_object_utils(ucie_trainer_seq)

  function new(string name = "");
    super.new(name);
    line = phase_line::type_id::create("line");
  endfunction

  // Software's action in a step that waits for it, empty by default
  virtual task train(ltsm_state_e state);
  endtask

  // Returns the UI of the PHY's present rate, which can be below the target
  protected function realtime link_ui();
    rate_e current_rate = rate_e'(cfg.phy_port[log.die_index].phy_port_vif.rate);
    return 1000.0 / rate_gts(current_rate) * 1ps;
  endfunction

  // Lanes that have to pass in a test of the local clock
  protected function bit [RESULT_LANES-1:0] data_and_valid();
    return VALID_ONLY | log.tx_lanes();
  endfunction

  // Returns whether training is over without a link. By default the design may
  // still try again without software, so only the time limit applies.
  protected virtual function bit gives_up(uvm_reg_data_t link);
    return 0;
  endfunction

  protected virtual function realtime time_limit();
    return cfg.train_limit;
  endfunction

  protected virtual function void fail(string id, string message);
    `uvm_error(id, message)
  endfunction

  localparam int TARGET_X8   = 1;
  localparam int TARGET_X16  = 2;
  localparam int TARGET_X256 = 6;

  // Returns whether a start by software first takes a link down that is up
  protected virtual function bit starts_over();
    return 1;
  endfunction

  // Called repeatedly while the link trains
  virtual task observe();
  endtask

  virtual task body();
    position       = log.phase_taps;
    log.taken_down = 0;
    if (starts) begin
      uvm_reg_data_t link_up_field;
      read_field(LINK_CTRL, "link_status", link_up_field);
      configure();
      start_training();
      if (link_up_field && starts_over()) wait_for_end();
    end
    serve_until_up();
    record_outcome();
  endtask

  virtual task configure();
    uvm_reg_data_t word;
    write_word("ucieRepairClkBypass", cfg.bypass_repairclk);
    log.settings.push_back(cfg.bypass_repairclk ? "clock Lane check BYPASSED" :
                           "clock Lane check runs");
    write_field("train_sw_jobs_en", "train_sw_jobs_en", 1);
    write_word("clkPhaseFromTable", 0);
    write_word("clkPhaseAutoApply", 1);
    if (!has_more) max_rate = target_rate;
    write_field("dvsec_id", "max_link_speed", max_rate);
    write_field(PHY_CTRL, "force_x8", is_narrow());
    if (cfg.asks_quadrature) begin
      write_field("part_cap_rsvd_2_0", "part_rx_clock_phase", 1);
      write_field(PHY_CTRL, "rx_clk_phase_sel", 1);
    end
    if (cfg.tx_adjust) begin
      write_field("part_cap_rsvd_2_0", "part_tarr_support", 1);
      write_field(PHY_CTRL, "tarr_en", 1);
    end
    read_word(LINK_CTRL, word);
    word = regs.word(LINK_CTRL).insert(word, "raw_format_enable", 1);
    word = regs.word(LINK_CTRL).insert(word, "target_link_speed", max_rate);
    word = regs.word(LINK_CTRL).insert(word, "target_link_width",
                                       target_width());
    word = regs.word(LINK_CTRL).insert(word, "start_link_training", 1);
    log.wants_raw_format = 1;
    write_word(LINK_CTRL, word);

    // Every error is reported, none is masked
    write_word("uncorr_err_status", 0);
    write_word("corr_err_mask", 0);
  endtask

  local function bit is_narrow();
    foreach (cfg.log[i]) if (cfg.log[i] == log) return cfg.narrow[i];
    return 0;
  endfunction

  local function int target_width();
    if (cfg.target_too_wide[log.die_index])
      return $urandom_range(TARGET_X256, TARGET_X16 + 1);
    return cfg.target_x8[log.die_index] ? TARGET_X8 : TARGET_X16;
  endfunction

  // Write of the link control above is already waiting when the reset ends
  virtual task start_training();
    write_word("ucieControllerRst", 0);
  endtask

  // Start on a link that is up takes it down first, slightly later
  local task wait_for_end();
    uvm_reg_data_t link_up_field = 1;
    for (int i = 0; i < RESULT_POLLS && link_up_field; i++)
      read_field(LINK_CTRL, "link_status", link_up_field);
    if (link_up_field)
      `uvm_error("no_training_from_active", {"expected ", log.get_name(),
        " to leave ACTIVE after a start, it stayed up"})
    log.link_up = 0;
  endtask

  local task serve_until_up();
    uvm_reg_data_t link, sts, cal, substate;
    ltsm_state_e   step;
    uvm_reg_data_t handled     = '1;
    uvm_reg_data_t last_status = '1;
    realtime       start       = $realtime;
    while ($realtime < start + time_limit()) begin
      read_word(LINK_CTRL, link);

      // Status bit stays set through a retrain
      log.link_up = field_of(link, LINK_CTRL, "link_status") &&
                    !field_of(link, LINK_CTRL, "link_training");
      if (log.link_up) begin
        log.enter_state(LtsmStateActive);
        break;
      end

      if (cfg.cut_valid && log.state() == LtsmStateTrainError) break;
      if (gives_up(link) || log.taken_down) break;
      observe();
      read_word(TRAIN_CTRL, sts);
      read_word(CAL, cal);
      log.waiting_for = describe(sts, cal);
      if (field_of(cal, CAL, "cal_pending")) pulse_field(CAL, "cal_sw_done");
      drop_old_results(sts);
      serve_partner(sts);

      substate = field_of(sts, TRAIN_CTRL, "train_sts_substate");
      if (substate != last_status) begin
        handled     = '1;
        last_status = substate;
      end
      if (field_of(sts, TRAIN_CTRL, "train_sts_waiting_for_job") &&
          substate != handled) begin
        step = ltsm_state_e'(substate);
        log.software_step = step.name();
        train(step);
        if (step == LtsmStateDataTrainCenter1 && leaves_one("behind"))
          leave_result(step, ClockPhaseCenter);
        if (log.taken_down) break;
        if (!left_step) pulse_field(TRAIN_CTRL, "train_ctrl_finish");
        left_step = 0;
        cfg.progress_vif.steps_done++;
        handled = substate;
      end
    end
  endtask

  // Remote's tests on its Receiver need the local clock
  protected task serve_partner(uvm_reg_data_t sts);
    answer_phase(sts);
    if (field_of(sts, TRAIN_CTRL, "train_sts_sweep_waiting")) answer_sweep();
  endtask

  // Remote sweeps its Receiver's eye with the local clock. By default it
  // gets a single point.
  protected virtual task answer_sweep();
    pulse_field(TRAIN_CTRL, "train_ctrl_finish");
  endtask

  // Remote's tests can request the center or an edge of the local eye
  local task answer_phase(uvm_reg_data_t sts);
    int wanted = eye_center;
    if (!field_of(sts, TRAIN_CTRL, "train_sts_phase_req")) return;
    if (eye_known) begin
      case (clock_phase_e'(field_of(sts, TRAIN_CTRL, "train_sts_phase")))
        ClockPhaseLeft:  wanted = eye_left;
        ClockPhaseRight: wanted = eye_right;
        default:     ;
      endcase
      if (wanted != position) move_clock(wanted);
    end
    pulse_field(TRAIN_CTRL, "train_ctrl_phase_done");
  endtask

  // Die can still be sending a pattern when its link is taken down, and the
  // clock must not move during it
  protected task move_clock(int wanted, bit edge_sel = log.edge_sel);
    if (log.taken_down) return;
    position = wanted;
    place_clock(line.coarse(wanted), line.taps(wanted), edge_sel);
  endtask

  // Leaves the clock inside the eye and remembers its edges
  protected task set_eye(
    int left_edge, int right, bit left_seen, bit edge_sel = log.edge_sel
  );
    eye_known  = 1;
    eye_left   = left_edge;
    eye_right  = right;
    eye_center = line.pick(left_edge, right);
    move_clock(eye_center, edge_sel);
  endtask

  // Clocks may run at a lower rate than the target. A clock that never
  // parks only needs the taps, as a whole extra cycle has no effect. The same
  // applies to a clock that can't be moved, where a sweep has no result.
  local task choose_line();
    uvm_reg_data_t rate;
    line = phase_line::type_id::create("line");
    read_word("freqSelObserved", rate);
    rate_now = rate_e'(rate);
    if (!clock_is_gated() || !cfg.clock_can_move) return;
    line = phase_line::at_rate(rate_now);
  endtask

  local function string describe(uvm_reg_data_t sts, uvm_reg_data_t cal);
    if (field_of(cal, CAL, "cal_pending")) return "software calibration";
    if (field_of(sts, TRAIN_CTRL, "train_sts_waiting_for_job"))
      return "software, for a test or the end of the step";
    if (field_of(sts, TRAIN_CTRL, "train_sts_job_busy"))
      return "a test in progress";
    if (field_of(sts, TRAIN_CTRL, "train_sts_phase_req"))
      return "software, for a clock phase the remote requested";
    if (field_of(sts, TRAIN_CTRL, "train_sts_sweep_waiting"))
      return "software, to end a sweep the remote runs";
    return "the remote, see the last sideband message";
  endfunction

  // Map shows the Lanes on which this die receives. It is compared with the
  // Lane reports in the last repair that both dies completed and with the Lanes
  // that the remote drives. Without a link it is checked once the die has given
  // up.
  local task check_lane_map();
    virtual link_if remote_link_vif = cfg.link_cfg[1 - log.die_index].link_vif;
    uvm_reg_data_t  shown;
    lanes_t         on_pins;
    if (log.kept_rx_lanes == 0 || !log.link_up) return;
    read_word("current_lane_map_lo_m0", shown);
    if (shown != uvm_reg_data_t'(log.kept_rx_lanes))
      `uvm_error("lane_map_shown", $sformatf(
        "expected %s to show the Lanes 0x%0h that it receives on, it shows 0x%0h",
        log.get_name(), log.kept_rx_lanes, shown))
    `uvm_info("lane_map_value", $sformatf("%s shows the map 0x%0h on a link after %s",
                                    log.get_name(), shown, log.map_case()),
              UVM_LOW)
    if (!cfg.shows_released_lanes()) return;

    // Remote that was reset since then has turned its Lanes off, and this die
    // is only notified later
    if (cfg.phy_log_vif[1 - log.die_index].ltsm_state inside
        {5'(LtsmStateReset), 5'(LtsmStateSbinit), 5'(LtsmStateTrainError)}) return;
    on_pins = remote_link_vif.across(~remote_link_vif.released[UCIE_LANES-1:0]);
    if (shown != uvm_reg_data_t'(on_pins))
      `uvm_error("lane_map_pins", $sformatf(
        "expected %s to show the Lanes 0x%0h that the remote drives, it shows 0x%0h",
        log.get_name(), on_pins, shown))
  endtask

  local task record_outcome();
    uvm_reg_data_t link, value;
    if (log.link_up) log.waiting_for = "nothing, the link is up";
    else if (log.taken_down) log.waiting_for = "software to start again";
    else if (!cfg.cut_valid)
      fail("link_down", $sformatf(
        "%s did not bring the link up in %0.0f us, it stopped in %s",
        log.get_name(), time_limit() / 1us, log.state().name()));
    read_word(LINK_CTRL, link);
    log.link_rate_gts =
      rate_gts(rate_e'(field_of(link, LINK_CTRL, "link_speed_enabled")));
    log.link_width_code = field_of(link, LINK_CTRL, "link_width_enabled");
    check_lane_map();
    read_field("uncorr_err_status", "uncorr_err_status", value);

    // Collects all errors of the die in the run, as software may clear them
    log.uncorrectable |= value;
    read_field("uncorr_err_severity", "corr_err_status", value);
    log.correctable |= value;
    read_word(STATE_LOG, link);
    read_word(OLDEST_STATE, value);
    log.settings.push_back($sformatf(
      "states on record, newest first, %h %h %h %h",
      8'(field_of(link, STATE_LOG, "err_log0_state_n_m0")),
      8'(field_of(link, STATE_LOG, "err_log0_state_nm1_m0")),
      8'(field_of(link, STATE_LOG, "err_log0_state_nm2_m0")),
      8'(field_of(value, OLDEST_STATE, "err_log1_state_nm3_m0"))));
  endtask

  // One test at the present setting
  task point_test(
    ltsm_state_e state, clock_phase_e phase, output test_result_t result
  );
    result = '{default: 0};
    if (log.taken_down) return;
    if (leaves_one("first") || (leaves_one("retrain") && log.in_retrain()))
      leave_result(state, phase);
    submit_job(state, own_job, phase);
    wait_result(state, result);
  endtask

  protected task submit_job(ltsm_state_e state, training_job_e kind, clock_phase_e phase);
    uvm_reg_data_t word = '0;
    number_result();
    word = regs.word(TRAIN_JOB).insert(word, "train_job_test_kind", kind);
    word = regs.word(TRAIN_JOB).insert(word, "train_job_substate", state);
    word = regs.word(TRAIN_JOB).insert(word, "train_job_clock_phase", phase);
    word = regs.word(TRAIN_JOB).insert(word, "train_job_go", 1);
    write_word(TRAIN_JOB, word);
  endtask

  // Waits for the result of the local test. Results for tests the remote
  // started share the queue. A link that is taken down ends the test without a
  // result.
  protected task wait_result(ltsm_state_e state, output test_result_t result);
    uvm_reg_data_t word;
    result = '{default: 0};
    for (int i = 0; i < RESULT_POLLS && !result.valid && !log.taken_down;
         i++) begin
      take_result(result);
      if (result.remote) result.valid = 0;
      if (result.valid) break;

      // Remote may need the local clock moved before it can answer
      read_word(TRAIN_CTRL, word);
      serve_partner(word);
    end
    if (!result.valid && !log.taken_down)
      `uvm_error("no_result", $sformatf("a test in %s gave no result",
                                        state.name()))
    if (result.valid && own_number < 0) log.results_unnumbered++;
    else if (result.valid) log.results_numbered++;
    if (result.valid && own_number >= 0 && int'(result.number) != own_number)
      `uvm_error("old_result_read", $sformatf(
        "expected result %0d for the test in %s, got result %0d with Lanes 0x%0h",
        own_number, state.name(), result.number, result.lanes))
  endtask

  // Oldest result in the queue, if there is one
  protected task take_result(output test_result_t result);
    uvm_reg_data_t word;
    result = '{default: 0};
    read_word(RESULT, word);
    if (!field_of(word, RESULT, "train_result_valid")) return;
    pulse_field(TRAIN_CTRL, "train_ctrl_fifo_pop");
    result.valid     = 1;
    result.remote    = field_of(word, RESULT, "train_result_is_remote");
    result.aggregate = field_of(word, RESULT, "train_result_aggregate_pass");
    result.lanes     = field_of(word, RESULT, "train_result_pass_vec");
    result.number    = field_of(word, RESULT, "train_result_seq_lo");
    log.next_result  = (result.number + 1) % SEQ_NUMBERS;

    // Result of the remote that arrived after the local job also uses a
    // number
    if (ahead > 0) ahead--;
    else if (result.remote && own_number >= 0)
      own_number = (own_number + 1) % SEQ_NUMBERS;
    if (result.remote) partner_result = result;
  endtask

  // Local result follows all results that already wait. An old one that
  // still waits has the next number, so counting the reads can't separate the
  // two.
  local task number_result();
    uvm_reg_data_t word;
    int            first = log.next_result;
    read_word(TRAIN_CTRL, word);
    ahead = field_of(word, TRAIN_CTRL, "train_sts_fifo_level");
    if (ahead > 0) begin
      read_word(RESULT, word);
      first = field_of(word, RESULT, "train_result_seq_lo");
    end
    own_number = first < 0 ? -1 : (first + ahead) % SEQ_NUMBERS;
  endtask

  // Queue keeps its results after a training that failed. They have to be
  // removed before the first test of the next training, while it can't have any
  // results yet.
  local task drop_old_results(uvm_reg_data_t sts);
    if (log.results_cleared == log.visits(LtsmStateSbinit) ||
        !(log.state() inside {AHEAD_OF_TESTS})) return;
    drop_results(sts);
    log.results_cleared = log.visits(LtsmStateSbinit);
  endtask

  protected task drop_results(uvm_reg_data_t sts);
    int unsigned dropped;
    if (field_of(sts, TRAIN_CTRL, "train_sts_fifo_level") == 0 ||
        $test$plusargs("KEEP_OLD_RESULTS")) return;
    take_all_results(dropped);
    partner_result = '{default: 0};
    `uvm_info("results_dropped", $sformatf(
      "%s dropped %0d results of an earlier training", log.get_name(),
      dropped), UVM_LOW)
  endtask

  protected task take_all_results(output int unsigned taken);
    test_result_t  unused;
    uvm_reg_data_t sts;
    taken = 0;
    read_word(TRAIN_CTRL, sts);
    while (field_of(sts, TRAIN_CTRL, "train_sts_fifo_level") > 0 &&
           !log.taken_down) begin
      take_result(unused);
      taken++;
      read_word(TRAIN_CTRL, sts);
    end
  endtask

  // Returns whether an injected fault leaves one result unread at this point,
  // which is ahead of the first test, ahead of the first one in a retrain, or
  // after the last one of a basic training
  local function bit leaves_one(string where);
    string wanted;
    return !left_one && $value$plusargs("OLD_RESULT=%s", wanted) &&
           wanted == where;
  endfunction

  local task leave_result(ltsm_state_e state, clock_phase_e phase);
    uvm_reg_data_t sts;
    left_one = 1;
    submit_job(state, own_job, phase);
    do begin
      read_word(TRAIN_CTRL, sts);
      serve_partner(sts);
    end while (field_of(sts, TRAIN_CTRL, "train_sts_fifo_level") == ahead &&
               !log.taken_down);
  endtask

  // For a run whose clock never moves, so that a running clock has no reason to
  // stop after the calibration of the clock receiver has started
  local task test_fixed_phase(
    ltsm_state_e state, bit [RESULT_LANES-1:0] group
  );
    test_result_t result;
    point_test(state, ClockPhaseCenter, result);
    if (log.taken_down) return;
    if ((result.lanes & group) != group)
      `uvm_error("fixed_phase_result", $sformatf(
        "expected Lanes 0x%0h to pass in %s at %0d taps, actual 0x%0h", group,
        state.name(), log.phase_taps, result.lanes))
    log.note("one test at the phase set before the training",
             "nothing to move");
  endtask

  // Moves the forwarded clock across its range and leaves it inside the widest
  // passing range, or at its old position if no phase passes. A gated clock is
  // swept at both edge selects of its gate, since the select that starts the
  // clock early enough depends on delays that software can't read.
  task center_clock(ltsm_state_e state, bit [RESULT_LANES-1:0] group);
    int unsigned old_taps   = log.phase_taps;
    int unsigned old_coarse = log.coarse_phase;
    bit          old_edge   = log.edge_sel;
    bit          best_edge  = log.edge_sel;
    bit          gated      = clock_is_gated();
    lane_sweep           points, best_points;
    lane_sweep::window_t eye;
    lane_sweep::window_t best = '{default: 0};
    lane_sweep::window_t whole;
    lane_sweep::window_t eyes [2];
    string               map_text, row;
    int                  width, data_edge;

    // Test holds these at one level or has opened their wires
    lanes_t              dead = log.stuck |
                                cfg.link_cfg[log.die_index].link_vif.opened;
    bit                  split;
    if (cfg.fixed_phase) begin
      test_fixed_phase(state, group);
      return;
    end
    choose_line();
    map_text = line.is_circle() ?
          $sformatf("phase at %0d taps in a circle", line.length()) :
          $sformatf("phase every %0d taps", cfg.phase_step_taps);
    for (int i = 0; i <= gated; i++) begin
      bit edge_sel = gated ? i == 0 : log.edge_sel;
      sweep_clock(state, group, edge_sel, points, eye, row);
      report_failed_phases(state, edge_sel);
      eyes[edge_sel] = eye;
      if (gated) map_text = {map_text, $sformatf(", select %b", edge_sel)};
      map_text = {map_text, " ", row};
      if (eye.found) map_text = {map_text, $sformatf(", passing %0d to %0d", eye.low,
                                           eye.high)};
      if (best_points == null ||
          eye.found && (!best.found ||
                        eye.high - eye.low > best.high - best.low)) begin
        best        = eye;
        best_edge   = edge_sel;
        best_points = points;
      end
    end

    // Points that weren't tested because the link went down have no result
    if (log.taken_down) return;
    sweep = best_points;
    if (!best.found) begin
      place_clock(old_coarse, old_taps, old_edge);
      if (best_points.passes_everywhere(group)) report_no_edge(state);
      else if (dead != 0 && others_pass(best_points, group & ~dead))
        log.remark("only the Lane with the injected fault fails");
      else if (losses_explain())
        fail("eye_first_ui_lost", $sformatf(
          "%s found no passing clock phase, as each lost the first UI",
          state.name()));
      else
        fail("no_eye", $sformatf("%s found no passing clock phase",
                                 state.name()));
      log.note(map_text, $sformatf("%0d taps as before", old_taps));
      return;
    end
    width = best.high - best.low;
    split = gated && find_data_edge(best, eyes[!best_edge], data_edge);
    if (split) begin
      map_text = {map_text, $sformatf(", data edge at %0d", data_edge)};
      width    = data_edge - best.low;
      if (best.high - data_edge > width) width = best.high - data_edge;
      best  = choose_side(best, data_edge);
    end else
      best.low = line.early_edge(best.low, best.high, best.high_known);
    whole = best;
    if (cfg.phase_to > 0 && target_rate == cfg.rate) begin
      if (best.low < int'(cfg.phase_from)) best.low = cfg.phase_from;
      if (best.high > int'(cfg.phase_to)) best.high = cfg.phase_to;
      if (best.low > best.high) begin
        fail("no_eye", $sformatf("no passing phase between %0d and %0d taps",
                                 cfg.phase_from, cfg.phase_to));
        return;
      end
      map_text = {map_text, $sformatf(", kept to %0d to %0d", best.low, best.high)};
    end
    set_eye(best.low, best.high, best.low_known, best_edge);
    log.note(map_text, describe_phase(), position - best.low, best.high - position,
             best.low_known, best.high_known);
    if (split && best.high == data_edge)
      log.remark("the clock starts a UI early, so Track is opposite to it");
    check_pick(state, best, whole, width);
    if (!best.low_known && !best.high_known) judge_no_edge(state, width);
    else if ((best.high - best.low) * phase_line::TAP_PS > log.ui_ps)
      log.remark("wider than one UI, so the sweep stepped over an edge");
  endtask

  // Lane on which the test injects a fault fails at every phase. It is the
  // only reason for a sweep without an eye if the eye of the other Lanes is as
  // wide as required.
  local function bit others_pass(
    lane_sweep points, bit [RESULT_LANES-1:0] others
  );
    int                  step = line.widest_step(cfg.phase_step_taps);
    lane_sweep::window_t eye  = points.whole_eye(others, step);
    if (points.passes_everywhere(others)) return 1;
    return eye.found &&
           eye.high - eye.low + 2 * step >= phase_line::least_eye(rate_now);
  endfunction

  // Gated clock passes on time and up to one UI early, so the data edge can
  // lie inside the passing range, where a coarse sweep may miss it. With the
  // other edge select the gate opens later. Then only a clock that is on time
  // passes, and that range starts at the data edge.
  local function bit find_data_edge(
    lane_sweep::window_t whole, lane_sweep::window_t late, output int data_edge
  );
    if (!line.is_circle() || !whole.found || !late.found || !late.low_known)
      return 0;
    for (int turn = -1; turn <= 1; turn++) begin
      data_edge = late.low + turn * line.length();
      if (data_edge > whole.low + int'(cfg.fine_step_taps) &&
          data_edge < whole.high)
        return 1;
    end
    return 0;
  endfunction

  // Clock on time is preferred, since Track then has the level of the
  // clock. Its range has to be at least half a UI wide, which leaves a quarter
  // UI to each edge. Otherwise the wider range is chosen.
  local function lane_sweep::window_t choose_side(
    lane_sweep::window_t whole, int data_edge
  );
    lane_sweep::window_t early   = whole;
    lane_sweep::window_t on_time = whole;
    early.high        = data_edge;
    early.high_known  = 1;
    on_time.low       = data_edge;
    on_time.low_known = 1;
    if (on_time.high - on_time.low >= line.ui() / 2) return on_time;
    return early.high - early.low > on_time.high - on_time.low ? early :
                                                                 on_time;
  endfunction

  // Every phase passed. Over a whole UI this is only valid for a clock that
  // can't be moved. A shorter sweep can lie inside a good eye, but shows no
  // margin.
  local function void judge_no_edge(ltsm_state_e state, int width);
    if (!cfg.clock_can_move)
      log.remark("no edge, as this PHY's clock can't be moved");
    else if (width * phase_line::TAP_PS < log.ui_ps)
      log.remark("no edge in less than one UI, so no margin is known");
    else report_no_edge(state);
  endfunction

  local function void report_no_edge(ltsm_state_e state);
    fail("eye_without_edge", $sformatf(
      "%s passed at every clock phase, so the sweep shows no eye",
      state.name()));
  endfunction

  // Clock has to end in the middle of an eye that is at least as wide as
  // the spec requires. The edges are only known to the last step of the sweep.
  // At the lowest rate the race at a gated clock may reduce a good eye.
  local function void check_pick(
    ltsm_state_e state, lane_sweep::window_t part, lane_sweep::window_t eye,
    int data_width
  );
    int least     = phase_line::least_eye(rate_now);
    int known     = 2 * cfg.fine_step_taps;
    int left_edge = position - part.low;
    int right     = part.high - position;
    if (left_edge < 0 || right < 0 || left_edge - right > ROUNDING ||
        right - left_edge > ROUNDING)
      `uvm_error("phase_pick", $sformatf(
        "expected a phase in the middle of %0d to %0d taps, chose %0d",
        part.low, part.high, position))
    if (cfg.lane_skew_taps > 0 && state == LtsmStateDataTrainCenter2 &&
        !(eye.low_known && eye.high_known))
      `uvm_error("eye_width", "expected both edges of the eye after the deskew")
    if (!eye.low_known || !eye.high_known ||
        eye.high - eye.low + known >= least) return;

    // Test adds more skew than a receiver has to take without a deskew, so
    // the eye is narrow until then
    if (cfg.lane_skew_taps > 0 && state == LtsmStateDataTrainCenter1)
      log.remark($sformatf("the skew of the Lanes leaves %0d taps of the eye",
                           eye.high - eye.low));
    else if (line.is_circle() && line.is_lowest_rate() &&
        data_width + known >= least)
      log.remark($sformatf("the clock has %0d taps, the spec's eye has %0d",
                           eye.high - eye.low, least));
    else if (losses_explain())
      `uvm_error("eye_first_ui_lost", $sformatf(
        {"expected an eye of %0d taps or more, actual %0d, as the phases beside ",
         "it lost the first UI"}, least, eye.high - eye.low))
    else
      `uvm_error("eye_width", $sformatf(
        "expected an eye of %0d taps or more, actual %0d", least,
        eye.high - eye.low))
  endfunction

  // Returns whether the eye would be wide enough if no phase had lost the first
  // UI of a burst after an idle time of the clock, which is a limit of the
  // receiver. If a single phase failed for an unknown reason, the limit doesn't
  // explain the narrow eye.
  local function bit losses_explain();
    int least = phase_line::least_eye(rate_now);
    bit wide;
    foreach (kept_eye[i]) begin
      if (unexplained[i] > 0) return 0;
      if (kept_eye[i].found && lost_phases[i] > 0 &&
          kept_eye[i].high - kept_eye[i].low + 2 * cfg.fine_step_taps >= least)
        wide = 1;
    end
    return wide;
  endfunction

  local function string describe_phase();
    if (!clock_is_gated())
      return $sformatf("%0d taps", log.phase_taps);
    return $sformatf("select %b, coarse phase %0d, %0d taps", log.edge_sel,
                     log.coarse_phase, log.phase_taps);
  endfunction

  // One sweep at one edge select. After a coarse one, both edges are narrowed
  // down to the fine step.
  local task sweep_clock(
    ltsm_state_e state, bit [RESULT_LANES-1:0] group, bit edge_sel,
    output lane_sweep points, output lane_sweep::window_t eye,
    output string map_text
  );
    int positions [$];
    int step = line.widest_step(cfg.phase_step_taps);
    bit pass;
    lane_sweep kept;
    points                = lane_sweep::type_id::create("points");
    kept                  = lane_sweep::type_id::create("kept");
    lost_phases[edge_sel] = 0;
    edge_phases[edge_sel] = 0;
    unexplained[edge_sel] = 0;
    line.get_points(cfg.phase_step_taps, positions);
    foreach (positions[i]) begin
      test_phase(state, positions[i], group, pass, edge_sel);
      points.add(positions[i], last_result.lanes);
      kept.add(positions[i], !pass && lost_first ? '1 : last_result.lanes);
      kept_eye[edge_sel] = kept.widest(group);
      eye = points.whole_eye(group, step);

      // One whole eye with both edges found is enough in a quick sweep. On a
      // circle it could be the UI before the right one.
      if (cfg.quick_sweep && !line.is_circle() && eye.low_known &&
          eye.high_known && eye.high - eye.low >= MIN_EYE) break;
    end
    map_text = points.map(group);
    if (line.is_circle()) begin
      // Single point that fails is the data edge between a clock that starts
      // a UI early and one that starts on time. An eye can also lie across the
      // point where the circle closes.
      points.bridge();
      points.repeat_after(line.length());
      eye = points.whole_eye(group, step);

      // Without a known late edge the first UI can't be determined
      if (!eye.high_known) eye.found = 0;
    end
    if (!eye.found) return;
    if (eye.low_known) find_edge(state, group, eye.low, eye.low - step);
    if (eye.high_known) find_edge(state, group, eye.high, eye.high + step);
  endtask

  // Includes the phases that were tested to narrow the edges down
  local function void report_failed_phases(ltsm_state_e state, bit edge_sel);
    `uvm_info("sweep_losses", $sformatf(
      {"%s select %b, phases that failed, %0d with the first UI lost, %0d ",
       "sampled on an edge of Valid, %0d with neither"}, state.name(),
      edge_sel, lost_phases[edge_sel], edge_phases[edge_sel],
      unexplained[edge_sel]), UVM_LOW)
  endfunction

  // Lost UI is checked first, as it explains the failure wherever the samples
  // were
  local function void sort_failed_phase(
    ltsm_state_e state, int taps, bit edge_sel
  );
    virtual first_ui_if first_ui_vif = cfg.first_ui_vif[1 - log.die_index];
    string reason;
    if (first_ui_vif.lost > 0) begin
      lost_phases[edge_sel]++;
      reason = $sformatf("lost %0d UI at most", first_ui_vif.most_lost);
    end else if (first_ui_vif.on_edge > 0) begin
      edge_phases[edge_sel]++;
      reason = "sampled on an edge of Valid";
    end else begin
      unexplained[edge_sel]++;
      reason = "neither lost a UI nor sampled on an edge";
    end
    `uvm_info("phase_failed", $sformatf("%s select %b, phase %0d %s, %s",
      state.name(), edge_sel, taps, reason, first_ui_vif.describe_edge()), UVM_LOW)
  endfunction

  // Several tests of a gated clock have to pass, each from a fresh start
  task test_phase(
    ltsm_state_e state, int wanted, bit [RESULT_LANES-1:0] group,
    output bit pass, input bit edge_sel = log.edge_sel
  );
    int           tests = clock_is_gated() ? cfg.gated_tests : 1;
    test_result_t result;
    last_result = '{lanes: '1, default: 0};
    for (int i = 0; i < tests; i++) begin
      move_clock(wanted, edge_sel);
      cfg.first_ui_vif[1 - log.die_index].clear();
      point_test(state, ClockPhaseCenter, result);
      last_result.valid = result.valid;
      last_result.lanes &= result.lanes;
      pass = (last_result.lanes & group) == group;
      if (!pass) break;
    end
    lost_first = cfg.first_ui_vif[1 - log.die_index].lost > 0;
    if (!pass && result.valid) sort_failed_phase(state, wanted, edge_sel);
    show_point(state, $sformatf("select %b, phase", edge_sel), wanted,
               last_result);
  endtask

  function void show_point(
    ltsm_state_e state, string description, int setting, test_result_t result
  );
    `uvm_info("sweep_point", $sformatf("%s %s %0d, Lanes that pass 0x%0h",
      state.name(), description, setting, result.lanes), UVM_LOW)
  endfunction

  // Halves the distance between a phase that passes and one that fails
  task automatic find_edge(
    ltsm_state_e state, bit [RESULT_LANES-1:0] group, ref int passing_phase,
    input int failing_phase
  );
    int middle;
    bit pass;
    while (passing_phase - failing_phase > int'(cfg.fine_step_taps) ||
           failing_phase - passing_phase > int'(cfg.fine_step_taps)) begin
      middle = (passing_phase + failing_phase) / 2;
      test_phase(state, middle, group, pass);
      if (pass) passing_phase = middle;
      else failing_phase = middle;
    end
  endtask
endclass
