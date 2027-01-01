// Pattern without bursts is as long as its start request defines, regardless
// of Valid. One high UI after it changes no result, although no error is
// allowed. If the pattern is longer than the state requires and Valid stays low
// until its end, the test fails
class pattern_end_test extends every_rate_test;
  localparam int unsigned THRESHOLD_MOST = 8;
  localparam int unsigned TESTS = 6;

  // With this postamble any PHY delivers the data directly after the pattern. A
  // lost end has to be detected without that as well
  localparam int unsigned EXTRA_POSTAMBLE_LEAST = 3;

  `uvm_component_utils(pattern_end_test)

  // Seed with lost ends may have no room for the other kind, so only all
  // seeds together have to cover both
  covergroup run_ends with function sample(bit has_lost, bit has_spoiled);
    option.per_instance = 1;
    option.comment = "patterns without their end, and with Valid high after";
    lost: coverpoint has_lost;
    spoiled: coverpoint has_spoiled {bins yes = {1};}
    both: cross lost, spoiled;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    run_ends = new();
  endfunction

  // Seed selects the pattern, whether it ends within a word, whether ends
  // get lost, and otherwise whether it has the usual length, so that 16
  // consecutive seeds cover all of them
  protected virtual function void adjust_config();
    int unsigned seed = $get_initial_random_seed();
    pattern_kind_e kind = seed[0] ? PatternKindLaneId : PatternKindLfsr;
    bit drops_pattern_end = drops_ends();
    bit ends_in_word = seed[2];
    bit is_usual = !drops_pattern_end && seed[3];
    bit is_long = drops_pattern_end || $urandom_range(1);
    super.adjust_config();
    if (!is_usual) begin
      cfg.remote.debug_settings =
          pattern_settings::type_id::create("debug_settings");
      cfg.remote.debug_settings.draw_length(kind, is_long, ends_in_word);
      cfg.remote.debug_valid_ui =
          pattern_settings::draw_valid_length(is_long, ends_in_word);
    end
    cfg.remote.error_threshold =
        16'(drops_pattern_end ? $urandom_range(THRESHOLD_MOST) : 0);
    cfg.remote.extra_postamble_groups =
        $urandom_range(remote_choices::EXTRA_POSTAMBLE_MOST,
                       drops_pattern_end ? 0 : EXTRA_POSTAMBLE_LEAST);
    cfg.remote.fewest_tests = TESTS;
    cfg.remote.most_tests = TESTS;
    cfg.spoiled_tests_percent = PERCENT;
    cfg.post_randomize();
  endfunction

  protected virtual function bit drops_ends();
    return $get_initial_random_seed() / 2 % 2 == 1;
  endfunction

  virtual task run_stimulus();
    env.test_errors.spoils_pattern_ends = 1;
    env.test_errors.drops_pattern_ends = drops_ends();
    super.run_stimulus();
  endtask

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    run_ends.sample(env.test_errors.ends_lost != 0,
                    env.test_errors.ends_spoiled != 0);
    `uvm_info("pattern_ends_summary", $sformatf(
        {"%0d with Valid high after them, %0d without room and ",
         "%0d with Valid lost"},
        env.test_errors.ends_spoiled, env.test_errors.ends_without_room,
        env.test_errors.ends_lost), UVM_LOW)
    if (env.test_errors.ends_spoiled == 0 &&
        env.test_errors.ends_without_room == 0 && !cfg.phy.ends_at_last_high)
      `uvm_error("end_errors_injected",
                 "expected Valid high after a test, actual none")
    if (env.test_errors.drops_pattern_ends && env.test_errors.ends_lost == 0)
      `uvm_error("end_messages_lost", "expected a test without its end, actual none")
  endfunction
endclass
