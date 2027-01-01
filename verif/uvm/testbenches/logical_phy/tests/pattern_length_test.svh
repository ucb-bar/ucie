// Software of either die changes the pattern length of the tests in the states.
// The pattern may be longer than usual, and it may end within a word
class pattern_length_test extends every_rate_test;
  localparam int unsigned LENGTHS = 8;
  localparam int unsigned ONLY_WE = 0;
  localparam int unsigned ONLY_THE_REMOTE = 1;
  localparam int unsigned SIDES = 3;

  `uvm_component_utils(pattern_length_test)

  covergroup lengths with function sample(pattern_kind_e kind, bit [15:0] ui,
                                          bit is_from_remote);
    option.per_instance = 1;
    option.comment = "D2C continuous patterns of another length";
    pattern: coverpoint kind {
      bins kinds[] = {PatternKindLfsr, PatternKindLaneId, PatternKindValid};
    }
    is_long: coverpoint ui > pattern_settings::length_of(kind);
    ends_in_word: coverpoint ui % WORD_UI != 0;
    sender: coverpoint is_from_remote;
    all: cross pattern, is_long, ends_in_word, sender;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    lengths = new();
  endfunction

  // Local software has one length for all tests, including those of Valid.
  // The seed selects the pattern, its length and the die, so that 24
  // consecutive seeds cover all of them
  protected virtual function void adjust_config();
    int unsigned seed = $get_initial_random_seed();
    pattern_kind_e kind = seed[0] ? PatternKindLaneId : PatternKindLfsr;
    bit is_long = seed[1];
    bit ends_in_word = seed[2];
    int unsigned requester_side = seed / LENGTHS % SIDES;
    super.adjust_config();
    if (requester_side != ONLY_THE_REMOTE) begin
      cfg.overrides_tests = 1;
      cfg.test_setup.draw_length(kind, is_long, ends_in_word);
      draw_threshold();
      cfg.test_setup.clock_phase = 0;
      lengths.sample(cfg.test_setup.kind, cfg.test_setup.burst_ui, 0);
      lengths.sample(PatternKindValid, cfg.test_setup.burst_ui, 0);
      if (requester_side == ONLY_WE) return;
    end
    cfg.remote.debug_settings =
        pattern_settings::type_id::create("debug_settings");
    cfg.remote.debug_settings.draw_length(kind, is_long, ends_in_word);
    cfg.remote.debug_valid_ui =
        pattern_settings::draw_valid_length(is_long, ends_in_word);
    lengths.sample(cfg.remote.debug_settings.kind,
                   cfg.remote.debug_settings.burst_ui, 1);
    lengths.sample(PatternKindValid, cfg.remote.debug_valid_ui, 1);
    `uvm_info("pattern_lengths", $sformatf("remote %s, Valid %0d UI",
        cfg.remote.debug_settings.convert2string(), cfg.remote.debug_valid_ui),
        UVM_LOW)
  endfunction
endclass
