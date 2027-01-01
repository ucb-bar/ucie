// With a continuous clock Valid carries a few words of the pattern, stops, and
// then carries the complete pattern. The test has to fail, but the design takes
// the first words as the end of an older pattern and passes it, which is a
// known limit. The run fails if the design no longer has this limit
class few_words_ahead_test extends pattern_ahead_test;
  local pattern_ahead_catcher known_limit;

  `uvm_component_utils(few_words_ahead_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function bit needs_free_clock();
    return 1;
  endfunction

  protected virtual function void choose_words(output int unsigned least,
                                               output int unsigned most);
    least = 1;
    most = cfg.phy.words_held_most - 1;
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    known_limit = pattern_ahead_catcher::type_id::create("known_limit");
    known_limit.counted = env.from_remote.faults.counted;
    known_limit.words_most = cfg.phy.words_held_most;
    uvm_report_cb::add(null, known_limit);
  endfunction

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    if (known_limit.reports == 0)
      `uvm_error("known_limit_shown",
                 "expected a pass with the pattern ahead, actual none")
  endfunction
endclass
