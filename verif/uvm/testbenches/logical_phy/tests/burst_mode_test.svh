// Local software replaces the tests of the states with Burst mode, and the
// remote sends and expects exactly those settings. The remote may test in
// bursts too
class burst_mode_test extends every_rate_test;
  localparam int unsigned BURST_WORDS_MOST = 64;
  localparam int unsigned IDLE_UI_MOST = 200;

  // Selects different burst settings for the two dies
  localparam int unsigned REMOTE_SHIFT = 4;

  `uvm_component_utils(burst_mode_test)

  covergroup bursts with function sample(pattern_settings settings,
                                         bit is_from_remote);
    option.per_instance = 1;
    option.comment = "D2C burst mode, lengths that end within a word too";
    length: coverpoint settings.burst_ui {
      bins within_word[] = {8, 16, 24};
      bins beyond_word[] = {40, 48};
      bins whole_words = {[WORD_UI:$]} with (item % WORD_UI == 0);
      bins others = default;
    }
    kind: coverpoint settings.kind {
      bins kinds[] = {PatternKindLfsr, PatternKindLaneId};
    }
    sender: coverpoint is_from_remote;
    all: cross length, kind, sender {
      // Burst contains only complete Lane IDs
      ignore_bins half_a_number = binsof(kind) intersect {PatternKindLaneId} &&
                                  binsof(length) intersect {8, 24, 40};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    bursts = new();
  endfunction

  // Seed selects the bursts, so that consecutive seeds cover all of them in
  // both directions
  protected virtual function void adjust_config();
    int unsigned seed = $get_initial_random_seed();
    super.adjust_config();
    cfg.overrides_tests = 1;
    cfg.test_setup.draw_bursts(BURST_WORDS_MOST, IDLE_UI_MOST, seed);
    shape_idle(cfg.test_setup);
    draw_threshold();
    cfg.test_setup.clock_phase = 0;
    bursts.sample(cfg.test_setup, 0);

    // In every second group of seeds the remote runs its tests without settings
    // of software
    if (seed / pattern_settings::BURST_CHOICES % 2 == 1) return;
    cfg.remote.debug_settings =
        pattern_settings::type_id::create("debug_settings");
    cfg.remote.debug_settings.draw_bursts(BURST_WORDS_MOST, IDLE_UI_MOST,
                                          seed + REMOTE_SHIFT);
    shape_idle(cfg.remote.debug_settings);
    bursts.sample(cfg.remote.debug_settings, 1);
  endfunction

  // Local Receiver may test in bursts as well, in the states that tune it
  virtual task run_stimulus();
    env.tuner.runs_tests = $urandom_range(1);
    super.run_stimulus();
  endtask

  // Overridden by tests that require one kind of idle time
  protected virtual function void shape_idle(pattern_settings settings);
  endfunction
endclass
