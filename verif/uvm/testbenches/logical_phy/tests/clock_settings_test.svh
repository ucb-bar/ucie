// Software selects the end of the forwarded clock. The postamble lasts the
// programmed number of words and never less than the spec's minimum. For a PHY
// that doesn't support a high park the clock can always park low
class clock_settings_test extends retrain_test;
  localparam int unsigned WORDS[] = '{0, 1, 2, 3, 7, 31};

  `uvm_component_utils(clock_settings_test)

  covergroup settings with function sample(int unsigned words, bit parks_low,
                                           bit is_quarter_rate);
    option.per_instance = 1;
    option.comment = "PHY-CLK, the postamble and the park that software sets";
    postamble: coverpoint words {bins set[] = {0, 1, 2, 3, 7, 31};}
    park: coverpoint parks_low;
    phases: coverpoint is_quarter_rate;
    both: cross postamble, park;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    settings = new();
  endfunction

  // Longest postamble at the lowest rate exceeds the message after the last
  // burst, so it ends in PHYRETRAIN
  protected virtual function void adjust_config();
    int unsigned seed = $get_initial_random_seed();
    super.adjust_config();
    if (WORDS[seed % WORDS.size()] != 31 || seed / WORDS.size() % 2 == 0)
      return;
    cfg.maximum_rate = DataRate4Gt;
    cfg.post_randomize();
  endfunction

  virtual task run_stimulus();
    int unsigned seed = $get_initial_random_seed();
    control_vif.postamble_words = WORDS[seed % WORDS.size()];

    // Twelve consecutive seeds cover each length with both park levels
    control_vif.parks_clock_low = (seed / WORDS.size() + seed) % 2;
    super.run_stimulus();
    settings.sample(control_vif.postamble_words, control_vif.parks_clock_low,
                    env.remote.status.receives_quarter_rate());
  endtask
endclass
