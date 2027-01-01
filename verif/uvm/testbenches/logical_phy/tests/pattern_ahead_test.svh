// Valid carries more words of the pattern than a PHY holds, stops, and then
// carries the complete pattern, because the remote continues after its count. A
// Receiver has already received the start of the pattern, so the test has to
// fail
class pattern_ahead_test extends noisy_early_test;
  `uvm_component_utils(pattern_ahead_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function bit sends_early_request();
    return 0;
  endfunction

  protected virtual function void choose_words(output int unsigned least,
                                               output int unsigned most);
    least = cfg.phy.words_held_most + 2;
    most = 2 * least;
  endfunction

  virtual task run_stimulus();
    choose_words(env.test_errors.words_ahead_least,
                 env.test_errors.words_ahead_most);
    super.run_stimulus();
  endtask
endclass
