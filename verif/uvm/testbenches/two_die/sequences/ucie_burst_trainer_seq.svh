// Runs tests with other settings in the training steps where software can start
// one. Either a register makes the die run its own tests with these settings,
// or the testbench changes the request on the wire and sends the matching
// pattern. The other die then has a remote with settings and a clock that the
// design never uses.
class ucie_burst_trainer_seq extends ucie_basic_trainer_seq;
  localparam int    TESTS       = 6;
  localparam int    NOISE_TESTS = 24;
  localparam string OVERRIDE    = "train_ts_override_en";
  localparam string PATTERN     = "ts1_data_pattern_m0";
  localparam string COUNTS      = "ts2_idle_count_m0";
  localparam string LIMITS      = "ts4_repair_lane_mask_m0";

  // Length requested by the die in the step where the clock is centered
  localparam int    USUAL_UI = 4096;

  // The same for a test of Valid, and for one with Lane numbers
  localparam int USUAL_VALID_UI  = 1024;
  localparam int USUAL_NUMBER_UI = 2048;

  // Room for the longest pattern of the die, unless the run sets more
  localparam int    LONGEST_UI = 8000;

  // Offset from the edge between two UI
  localparam real         INTO_UI       = 0.1;
  localparam logic [15:0] TX_POINT_TEST = 16'h8501;

  // Minimum postamble of a gated clock, and the time without an edge that shows
  // that it has stopped
  localparam int POSTAMBLE_UI = burst_settings::POSTAMBLE_UI;
  localparam int PARKED_UI    = 32;
  localparam int WORD_GROUPS  = WORD_UI / burst_settings::GROUP_UI;

  // Largest number of good frames after the noise
  localparam int MOST_GOOD = 16;
  localparam int MOST_DROP = 8;

  // If Valid is missing for longer, a PHY detects the end of the burst
  localparam int MOST_LOW_UI   = 6;
  localparam int VALID_HIGH_UI = burst_settings::GROUP_UI / 2;

  // Noise in at most this many words, followed by this many frames of low
  // Valid, may be noise ahead of the pattern
  localparam int IDLE_WORDS = 3;
  localparam int IDLE_DROP  = 2;

  // PHY may hold back this many words of the end when a gated clock stops, so
  // a start that is equally late can't be distinguished from this case. With
  // this many words of postamble an idle word follows the pattern, and then the
  // two cases can be distinguished.
  localparam int HELD_WORDS     = 6;
  localparam int LONG_POSTAMBLE = 5;

  // Idle times without a gap, around one group and around one word, and the
  // reset value of the register
  localparam int    IDLES [] = '{0, 1, 3, 4, 5, 7, 8, 9, 13, 16, 31, 32, 33,
                                 100};

  // 16 consecutive iterations of the 16 UI of a Lane number
  localparam int    LEAST_RUN_UI = 256;

  local bit early_override;

  // UI of Valid to invert, counted from the first one of the pattern
  local bit turned [];

  // The other die can't distinguish the noise from what a good link may show
  local bit may_pass;

  `uvm_object_utils(ucie_burst_trainer_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  // Override is on before the training starts, so the test of the Lanes in
  // MBINIT also uses the registers. It has to pass, unless the bursts are
  // intentionally too short.
  virtual task configure();
    if (runs("repairmb")) begin
      burst_settings settings;
      draw(settings, 0, 1, cfg.burst_kind != "too_short");
      write_setup(settings.request());
      override_on(settings.request());
      early_override = 1;
      `uvm_info("burst_test", {"MBINIT.REPAIRMB on the registers, ",
                               settings.convert2string()}, UVM_LOW)
    end
    super.configure();
  endtask

  virtual task train(ltsm_state_e state);
    if (early_override) begin
      override_off();
      check_repairmb();
    end
    early_override = 0;
    super.train(state);
    case (state)
      LtsmStateValTrainCenter:
        if (runs("own_valid"))    test_own(state, VALID_ONLY);
      LtsmStateDataTrainCenter1: begin
        if (runs("own_data"))     test_own(state, data_and_valid());
        if (runs("remote"))       test_remote(state);
      end
      LtsmStateDataTrainVref:
        if (runs("own_receiver")) test_own(state, data_and_valid());
      default: ;
    endcase
  endtask

  // Every Lane works, so a test that has to pass keeps all of them in use, in
  // both directions. The link would also come up on fewer Lanes.
  local function void check_repairmb();
    if (cfg.burst_kind == "too_short") return;
    if (log.kept_rx_lanes != '1)
      `uvm_error("repairmb_lanes", $sformatf(
        "expected %s to receive on all Lanes after REPAIRMB, actual 0x%0h",
        log.get_name(), log.kept_rx_lanes))
  endfunction

  // Run of all parts excludes REPAIRMB if it is requested in bursts
  protected virtual function bit runs(string part);
    if (cfg.wants_only("bursts")) return part != "repairmb";
    return cfg.wants(part);
  endfunction

  local task draw(
    output burst_settings settings, input bit valid_only, input bit is_local_test,
    input bit has_to_pass = 0, input int only_idle = -1,
    input int past_ui = 0, input bit has_to_stop = 0
  );
    bit ok;
    settings                 = burst_settings::type_id::create("settings");
    settings.valid_only      = valid_only;
    settings.own             = is_local_test;
    settings.has_to_pass     = has_to_pass;
    settings.only_idle       = only_idle;
    settings.has_to_stop     = has_to_stop;
    settings.fixed_ui        = cfg.burst_ui + past_ui;
    settings.fixed_idle      = cfg.burst_idle;
    settings.fixed_postamble = cfg.burst_postamble;
    settings.fixed_times     = cfg.burst_times;
    if (is_local_test && cfg.burst_ui > 0)
      settings.most_ui = cfg.burst_ui > LONGEST_UI ? cfg.burst_ui : LONGEST_UI;
    if (only_idle < 0) settings.only_kind = cfg.burst_kind;

    // One burst of 256 UI contains all 16 iterations
    if (has_to_pass && cfg.knows_short_idle && cfg.burst_ui == 0)
      ok = settings.randomize() with {
        burst >= LEAST_RUN_UI || !(idle inside {[1:3]});
      };
    else
      ok = settings.randomize();
    if (!ok) `uvm_fatal("randomize_failed", "no settings for a test in bursts")
  endtask

  // Registers replace the values of the step while the bit is set
  protected task override_on(test_request_t request);
    write_field("train_sw_jobs_en", OVERRIDE, 1);
    cfg.debug_test[log.die_index] = '{runs: 1, request: request};
  endtask

  protected task override_off();
    write_field("train_sw_jobs_en", OVERRIDE, 0);
    cfg.debug_test[log.die_index].runs = 0;
  endtask

  local task test_own(ltsm_state_e state, bit [RESULT_LANES-1:0] group);
    bit in_turn = cfg.burst_kind == "idles";
    int tests   = in_turn ? IDLES.size() :
                  cfg.spoil == "noise" ? NOISE_TESTS : TESTS;
    bit ended;
    for (int i = 0; i < tests; i++) begin
      burst_settings settings;
      draw(settings, group == VALID_ONLY, 1, 0, in_turn ? IDLES[i] : -1,
           past_ui(i));
      write_setup(settings.request());
      override_on(settings.request());
      if (cfg.spoil == "") run_test(state, "own", settings, group, ended);
      else run_spoiled(state, settings, group, ended,
                       stays_intact(i));
      override_off();
      if (!ended) return;
    end
  endtask

  // Returns how far each pattern ends after the whole words of the run's
  // setting, alternating from one to three groups. Two tests share each length.
  // One of them has no loss and has to pass.
  local function int past_ui(int test);
    if (cfg.spoil != "last_stop") return 0;
    if (cfg.burst_kind == "part_ids") return burst_settings::LANE_ID_UI;
    return (test / 2 % (WORD_GROUPS - 1) + 1) * burst_settings::GROUP_UI;
  endfunction

  // One Lane of the test gets a wrong UI, or Valid is lost for a while. The
  // test may not start, so this task doesn't wait for the pattern. For an
  // intact pattern only the clock is stopped.
  local task run_spoiled(
    ltsm_state_e state, burst_settings settings,
    bit [RESULT_LANES-1:0] group, output bit ended, input bit intact
  );
    bit [RESULT_LANES-1:0] wrong_lanes = intact ? '0 : VALID_ONLY;
    if (one_wrong_ui() && !intact && group != VALID_ONLY)
      do wrong_lanes = 1 << $urandom_range(UCIE_LANES - 1);
      while ((wrong_lanes & group) == 0);
    if (cfg.spoil == "noise") draw_noise(settings);
    fork begin
      fork
        spoil_pattern(settings, wrong_lanes);
      join_none
      run_test(state, intact ? "intact" : "spoiled", settings, group, ended,
               wrong_lanes);
      disable fork;
    end join
    if (cfg.spoil == "noise") allow(0);
  endtask

  // Sets the number of errors with which a Lane still passes
  protected task allow(int unsigned errors);
    write_field(LIMITS, "ts4_max_err_per_lane_m0", errors);
    cfg.lane_errors[log.die_index] = errors;
  endtask

  // Valid is noise during the whole pattern except for its last frames, and in
  // a third of the tests it is lost for a while in between. The threshold is
  // lower than the resulting number of errors.
  local task draw_noise(burst_settings settings);
    int groups        = settings.burst / burst_settings::GROUP_UI;
    int good_ui_count = $urandom_range(MOST_GOOD);
    int drop          = $urandom_range(2) == 0 ? $urandom_range(MOST_DROP, 1) : 0;
    int wrong         = 0;
    int late          = 0;
    int noisy;

    // PHY of a gated clock waits for at most one lost frame
    if (clock_is_gated() && drop > 1) drop = 1;
    if (good_ui_count >= groups) good_ui_count = groups - 1;
    if (drop >= groups - good_ui_count) drop = 0;
    noisy = (groups - good_ui_count - drop) * burst_settings::GROUP_UI;
    while (wrong == 0) begin
      int low = 0;
      late = 0;
      turned = new [noisy + drop * burst_settings::GROUP_UI];
      foreach (turned[i]) begin
        bit level = low == MOST_LOW_UI || i == noisy - 1 ||
                    1'($urandom_range(1));
        if (i >= noisy) level = 0;
        low = level ? 0 : low + 1;
        turned[i] = level ^ (i % burst_settings::GROUP_UI < VALID_HIGH_UI);
        wrong += int'(turned[i]);
        if (i >= HELD_WORDS * WORD_UI) late += int'(turned[i]);
      end
    end
    allow($urandom_range(wrong - 1));
    may_pass = noisy <= IDLE_WORDS * WORD_UI && drop >= IDLE_DROP;
    if (clock_is_gated() &&
        cfg.postamble_words[log.die_index] < LONG_POSTAMBLE &&
        late <= cfg.lane_errors[log.die_index]) may_pass = 1;
    `uvm_info("valid_noise", $sformatf(
      "%0d wrong UI in %0d noisy ones of Valid and %0d lost ones, %0d %s",
      wrong, noisy, drop * burst_settings::GROUP_UI,
      cfg.lane_errors[log.die_index], $sformatf(
        "allowed, %0d good frames after them", good_ui_count)), UVM_LOW)
  endtask

  // Each frame is aligned to its own rising edge, as the die's clock differs
  // slightly from that of the testbench
  local task make_noise(virtual link_if link_vif, realtime ui);
    foreach (turned[i]) begin
      if (i % burst_settings::GROUP_UI == 0) begin
        @(posedge link_vif.tx_valid);
        #(INTO_UI * ui);
      end else #(ui);
      link_vif.noise_valid = turned[i];
      link_vif.cut_in_pattern |= turned[i];
    end
    #(ui) link_vif.noise_valid = 0;
  endtask

  local function bit one_wrong_ui();
    return cfg.spoil inside {"last_word", "cut", "cut_end"};
  endfunction

  // Every second pattern shows that the same length passes without an error
  local function bit stays_intact(int test);
    return cfg.spoil inside {"last_stop", "cut", "cut_end", "noise"} &&
           test % 2 != 0;
  endfunction

  // If the length of a pattern cuts its last frame, one of its whole frames
  // gets the wrong UI, or the part of the last frame that is still within the
  // length.
  local task spoil_pattern(
    burst_settings settings, bit [RESULT_LANES-1:0] wrong_lanes
  );
    virtual link_if link_vif = cfg.link_cfg[log.die_index].link_vif;
    realtime        ui       = link_ui();
    int             words    = settings.burst / WORD_UI;
    if (one_wrong_ui()) begin
      int first   = (words - 1) * WORD_UI;
      int last_ui = words * WORD_UI - 1;
      int wrong_ui;
      int cut   = settings.burst / burst_settings::GROUP_UI *
                  burst_settings::GROUP_UI;
      if (cfg.spoil == "cut") begin
        first   = 0;
        last_ui = cut - 1;
      end else if (cfg.spoil == "cut_end") begin
        first   = cut;
        last_ui = settings.burst - 1;
      end
      wrong_ui = $urandom_range(last_ui, first);
      repeat (wrong_ui / burst_settings::GROUP_UI + 1) @(posedge link_vif.tx_valid);
      #((wrong_ui % burst_settings::GROUP_UI + INTO_UI) * ui);
      link_vif.noise       = wrong_lanes[UCIE_LANES-1:0];
      link_vif.noise_valid = wrong_lanes == VALID_ONLY;
      link_vif.cut_in_pattern |= link_vif.noise_valid;
      #(ui);
      link_vif.noise       = '0;
      link_vif.noise_valid = 0;
    end else if (cfg.spoil == "noise") begin
      if (wrong_lanes != 0) make_noise(link_vif, ui);
    end else begin
      // Last frame of a word that follows the usual length, or for a lost
      // tail also everything after it. Valid is already low when it is removed
      // and when it is restored.
      bit any   = cfg.spoil == "gap" || cfg.spoil == "tail";
      int first = any ? usual_ui(settings) / WORD_UI : words - 1;
      int word  = $urandom_range(words - 1, first);
      int lost  = 1;
      if (cfg.spoil == "tail")
        lost = settings.burst / burst_settings::GROUP_UI + 1 -
               (word + 1) * WORD_GROUPS;
      repeat ((word + 1) * WORD_GROUPS - 1) @(posedge link_vif.tx_valid);
      @(negedge link_vif.tx_valid) #(ui);
      link_vif.cut_valid = wrong_lanes != 0;
      link_vif.cut_in_pattern |= link_vif.cut_valid;
      repeat (lost) @(posedge link_vif.tx_valid);
      @(negedge link_vif.tx_valid) #(ui);
      link_vif.cut_valid = 0;
      if (cfg.spoil == "last_stop")
        stop_behind(link_vif, ui, settings.burst / burst_settings::GROUP_UI -
                               words * WORD_GROUPS);
    end
    `uvm_info("burst_test", $sformatf("%s the pattern, %s",
      wrong_lanes != 0 ? "spoiled" : "kept", cfg.spoil), UVM_LOW)
  endtask

  // Die's clock runs to the end of a word before it stops low, as in every
  // step of the training. A remote may stop 16 UI after the last group.
  local task stop_behind(virtual link_if link_vif, realtime ui, int groups);
    int went_on;
    repeat (groups) @(posedge link_vif.tx_valid);
    repeat (burst_settings::GROUP_UI + POSTAMBLE_UI) @(link_vif.tx_clk_p);
    #(ui / 4) link_vif.stop_clk = 1;
    wait_parked(link_vif, ui);
    went_on = int'((link_vif.t_clk - link_vif.t_last_valid) / ui + 0.5) -
              burst_settings::GROUP_UI;
    if (went_on != POSTAMBLE_UI || link_vif.tx_clk_p !== 1'b0 ||
        link_vif.rx_clk_p !== 1'b0)
      `uvm_error("burst_case", $sformatf(
        "expected the clock to stop low %0d UI after the data, actual %b %0d UI",
        POSTAMBLE_UI, link_vif.rx_clk_p, went_on))
    link_vif.stop_clk = 0;
  endtask

  // Inverts one UI of Valid on the wire to the other die, this many UI after
  // the start of a group. The groups are counted on the wires, which works with
  // and without a gap.
  protected task turn_valid(int group, int into, ref bit done);
    virtual link_if link_vif = cfg.link_cfg[log.die_index].link_vif;
    realtime        ui       = link_ui();
    repeat (group + 1) @(posedge link_vif.tx_valid);
    #((into + INTO_UI) * ui);

    // Wire no longer carries the requested pattern
    link_vif.cut_in_pattern = 1;
    link_vif.noise_valid    = 1;
    #(ui);
    link_vif.noise_valid = 0;
    done                 = 1;
  endtask

  // Returns once the die's own clock has stopped as well
  local task wait_parked(virtual link_if link_vif, realtime ui);
    bit parked;
    while (!parked) begin
      parked = 1;
      fork begin
        fork
          @(link_vif.tx_clk_p) parked = 0;
          #(PARKED_UI * ui);
        join_any
        disable fork;
      end join
    end
  endtask

  local function int usual_ui(burst_settings settings);
    if (settings.valid_only) return USUAL_VALID_UI;
    return settings.numbered ? USUAL_NUMBER_UI : USUAL_UI;
  endfunction

  protected task write_setup(test_request_t request);
    uvm_reg_data_t word;
    read_word(PATTERN, word);
    word = regs.word(PATTERN).insert(word, PATTERN, request.data_pattern);
    word = regs.word(PATTERN).insert(word, "ts1_valid_pattern_m0",
                                     request.valid_pattern);
    word = regs.word(PATTERN).insert(word, "ts1_clock_phase_m0",
                                     request.clock_phase);
    word = regs.word(PATTERN).insert(word, "ts1_training_mode_m0",
                                     request.burst_mode);
    word = regs.word(PATTERN).insert(word, "ts1_burst_count_m0",
                                     request.burst);
    write_word(PATTERN, word);
    read_word(COUNTS, word);
    word = regs.word(COUNTS).insert(word, COUNTS, request.idle);
    word = regs.word(COUNTS).insert(word, "ts2_iterations_m0",
                                    request.iterations);
    write_word(COUNTS, word);
  endtask

  // Local die requests its usual test. The testbench replaces the request
  // on the wire and sends the pattern for the new request.
  local task test_remote(ltsm_state_e state);
    virtual link_if link_vif = cfg.link_cfg[log.die_index].link_vif;
    test_request_t  usual    = '0;
    bit             ended;
    usual.burst      = USUAL_UI;
    usual.iterations = 1;
    for (int i = 0; i < TESTS; i++) begin
      burst_settings settings;
      test_request_t request;
      sb_edit_t      edit = '0;

      // Few settings leave room for a gated clock to stop, so every second test
      // requires it
      draw(settings, 0, 0, .has_to_stop(clock_is_gated() &&
                                        cfg.burst_kind == "" && i % 2 != 0));
      request    = settings.request();
      edit.match = sb_packet::match_message(sb_packet::OP_MSG_DATA,
                                            TX_POINT_TEST);
      edit.care                     = sb_packet::message_bits();
      edit.data_flip                = usual ^ request;
      edit.flip[sb_packet::DP_BIT]  = ^edit.data_flip;
      cfg.debug_test[log.die_index] = '{runs: 1, request: request};
      link_vif.edit_packet(edit);
      link_vif.send_pattern('{
        request:   request,
        ui:        link_ui(),
        lanes:     data_and_valid(),
        gated:     clock_is_gated(),
        postamble: settings.postamble,
        high:      cfg.high_in_gaps,
        extra:     cfg.extra_in_gaps,
        lead_in:   settings.lead_in,
        alone:     0});
      run_test(state, "remote", settings, data_and_valid(), ended);
      cfg.debug_test[log.die_index].runs = 0;
      if (!ended) return;
    end
  endtask

  // Test without a result leaves the die busy, so no other test can follow
  // it. One wrong UI fails its own Lane and no other, and without Valid any
  // Lane may fail.
  local task run_test(
    ltsm_state_e state, string die_name, burst_settings settings,
    bit [RESULT_LANES-1:0] group, output bit ended,
    input bit [RESULT_LANES-1:0] wrong_lanes = '0
  );
    test_result_t          result;
    bit [RESULT_LANES-1:0] wanted = group & ~wrong_lanes;
    bit [RESULT_LANES-1:0] actual_lanes;
    bit                    exact  = can_pass(settings.request()) &&
                                    (wrong_lanes == 0 || one_wrong_ui());
    string                 expected = "fail";
    if (exact) expected = $sformatf("pass on Lanes %h", wanted);
    `uvm_info("burst_test", $sformatf("%s in %s, %s", die_name, state.name(),
                                      settings.convert2string()), UVM_LOW)
    point_test(state, ClockPhaseCenter, result);
    ended        = result.valid;
    actual_lanes = result.lanes & group;
    `uvm_info("burst_test", $sformatf("%s in %s, Lanes that pass 0x%0h", die_name,
                                      state.name(), result.lanes), UVM_LOW)
    if (cfg.spoil == "noise" && wrong_lanes != 0 && may_pass)
      `uvm_info("noise_limit", $sformatf(
        "the test %s with noise that a good link could also have",
        actual_lanes == group ? "passed" : "failed"), UVM_LOW)
    else if (result.valid && (exact ? actual_lanes != wanted : actual_lanes == group))
      `uvm_error("burst_result", $sformatf(
        "expected the %s test in %s to %s with %s, Lanes that pass 0x%0h",
        die_name, state.name(), expected, settings.convert2string(), result.lanes))
  endtask
endclass
