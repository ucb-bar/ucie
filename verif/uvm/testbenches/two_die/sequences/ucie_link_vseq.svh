// Brings both dies up and then sends traffic in both directions at the same
// time
class ucie_link_vseq extends ucie_base_vseq;
  // Code that a die sends in PHYRETRAIN for the path of the retrain
  typedef enum logic [2:0] {
    RetrainCodeNothing = 3'b001,
    RetrainCodeSlowDown = 3'b010,
    RetrainCodeUseRepair = 3'b100
  } retrain_code_e;

  // Unit of the controller's timeout counters, 800 MHz at every rate
  localparam realtime CYCLE = 1250ps;

  // Time for both dies to go down, and the polling interval
  localparam realtime DOWN_LIMIT = 20us;
  localparam realtime DOWN_LOOK  = 10ns;
  localparam realtime DOWN_REST  = 1us;

  // Time limits for all whole words of a run and for the last of them to
  // arrive, and the wait for the TileLink words before them
  localparam realtime WORDS_TIME  = 100us;
  localparam realtime WORDS_LIMIT = 10us;
  localparam realtime WORDS_REST  = 1us;

  // Traffic at the end of every run
  localparam int LAST_WORDS = 64;
  localparam int LAST_READS = 2;

  // Duration of one test of a phase in training. It consists of the pattern at
  // 4 GT/s, the slowest rate, and the register accesses that start the test and
  // read its result
  localparam realtime PATTERN_TIME  = 4096 * 250ps;
  localparam realtime ACCESSES_TIME = 1200ns;

  int unsigned num_words = 256;

  // From here on the standard traffic is used, whatever settings the test used
  // before
  local bit at_the_end;

  // Training timeout of a die before a sequence changed it
  local int unsigned old_times [int];

  `uvm_object_utils(ucie_link_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    fork
      start_memories();
    join_none
    bring_up_and_check();
    if (!links_up()) return;
    send_traffic();
    for (int die = 0; die < NUM_DIES; die++)
      start_on(die, ucie_no_errors_seq::type_id::create("no_errors"));
  endtask

  // After every test, words and register accesses are sent in both directions
  // with every checker enabled, whatever the test did to the link. A test that
  // intentionally leaves the link down gets a new link here, without a fault. A
  // run that failed isn't changed.
  task post_body();
    p_sequencer.m_end_checker.tell("TEST_END");
    foreach (p_sequencer.m_pattern_checker[i])
      p_sequencer.m_pattern_checker[i].judge_none();
    if ($test$plusargs("NO_LAST_WORDS") || has_errors()) return;
    fork
      start_memories();
    join_none
    num_words  = LAST_WORDS;
    at_the_end = 1;
    judge_width_here(0);
    if (!p_sequencer.m_end_checker.links_active()) begin
      `uvm_info("last_words_before_down", "the test ends with the link down, so a new link follows",
                UVM_LOW)
      foreach (cfg.link_cfg[i]) cfg.link_cfg[i].link_vif.open_lanes('0);

      // Protocol Layer that still requests LinkReset or Disabled would enter
      // this state again after any reset
      for (int die = 0; die < NUM_DIES; die++) request(die, LinkDownStays);
      hold_in_reset();
      super.train_links(1);
      if (!check_link_up("at the end of the run")) return;
    end
    p_sequencer.last_words = 1;
    send_traffic();
    for (int die = 0; die < NUM_DIES; die++) read_across(die);
  endtask

  local static function bit has_errors();
    return run_outcome::errors_so_far() > 0;
  endfunction

  protected task read_across(int die);
    ucie_mailbox_seq mailbox = ucie_mailbox_seq::type_id::create("mailbox");
    mailbox.far_regs   = p_sequencer.regs[NUM_DIES - 1 - die];
    mailbox.accesses   = LAST_READS;
    mailbox.only_reads = 1;
    mailbox.limit      = cfg.access_limit;
    start_on(die, mailbox);
  endtask

  // Die that gave up a training shows the Lanes of the last repair that it
  // completed, not those of a repair that was cut short. Its remote can have
  // completed one repair fewer, if the last answer was lost. Before the first
  // repair of a training the map is empty.
  protected task check_map_kept(int die);
    ucie_status_field_seq map = ucie_status_field_seq::type_id::create("map");
    train_log             log = cfg.log[die];
    lanes_t               kept;
    p_sequencer.m_drive_checker[die].take_lost();
    kept = log.kept_rx_lanes;
    if (kept == 0) return;
    map.word = "current_lane_map_lo_m0";
    start_on(die, map);
    if (map.value != uvm_reg_data_t'(kept))
      `uvm_error("lane_map_kept", $sformatf(
        "expected %s to keep the map 0x%0h without a link, it shows 0x%0h",
        log.get_name(), kept, map.value))
    `uvm_info("lane_map_value", $sformatf(
      "%s shows the map 0x%0h without a link after %s", log.get_name(),
      map.value, log.map_case()), UVM_LOW)
  endtask

  // Returns whether a part of the test was selected, or none by name
  protected function bit runs(string part);
    return cfg.wants(part);
  endfunction

  task bring_up_and_check();
    loose_valid loose = loose_valid::type_id::create("loose");
    loose.cfg           = cfg;
    loose.until_pattern = cfg.loose_valid == "pattern";
    if (cfg.loose_valid != "")
      fork
        loose.run(0);
        loose.run(1);
      join_none
    fork
      bring_up();
    join
    if (cfg.loose_valid != "") loose.check();
    check_rate();
  endtask

  // Trains with a fault that allows no link. Both dies have to end in
  // TRAINERROR. The first training of a run also has to set the dies up.
  protected task train_in_vain(string description, bit again = 1);
    int unsigned earlier [NUM_DIES];

    // Log still shows the failure of the training before this one
    foreach (earlier[i]) earlier[i] = cfg.log[i].visits(LtsmStateTrainError);
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 1;
    fork
      train_links(again);
      begin
        realtime start = $realtime;
        while (!both_failed(earlier) && $realtime - start < cfg.train_limit)
          #(DOWN_LOOK);
        check_both_failed({"with ", description}, earlier);
        foreach (cfg.log[i]) cfg.log[i].taken_down = 1;
      end
    join
    if (links_up())
      `uvm_error("link_in_vain", {"expected no link with ", description})
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 0;
  endtask

  // Returns whether both dies are in TRAINERROR, and have entered it since
  // these earlier visits
  protected function bit both_failed(
    input int unsigned earlier [NUM_DIES] = '{default: 0}
  );
    foreach (cfg.log[i])
      if (cfg.log[i].state() != LtsmStateTrainError ||
          cfg.log[i].visits(LtsmStateTrainError) <= earlier[i]) return 0;
    return 1;
  endfunction

  protected function void check_both_failed(
    string description, input int unsigned earlier [NUM_DIES] = '{default: 0}
  );
    if (!both_failed(earlier))
      `uvm_error("not_both_failed", $sformatf(
        "expected both dies in TRAINERROR %s, they are in %s and %s", description,
        cfg.log[0].state().name(), cfg.log[1].state().name()))
  endfunction

  protected function void check_went_down(bit there, string where);
    if (!there)
      `uvm_error("down_stuck", $sformatf(
        "expected both dies in %s, they are in %s and %s", where,
        cfg.log[0].state().name(), cfg.log[1].state().name()))
  endfunction

  // Returns whether the checkers have reported a port where traffic is blocked.
  // More traffic would only wait there as well.
  protected function bit stands_still();
    foreach (p_sequencer.m_flow_checker[i])
      if (p_sequencer.m_flow_checker[i].too_long > 0) return 1;
    return 0;
  endfunction

  // Blocked traffic stays pending, as a new start of the link or of its credits
  // may still let it continue
  task send_traffic();
    process traffic;
    bit     done;
    foreach (p_sequencer.m_clk_checker[i]) p_sequencer.m_clk_checker[i].watch(1);
    fork
      begin
        traffic = process::self();
        if (at_the_end) plain_traffic();
        else traffic_both_ways();
        done = 1;
      end
    join_none
    fork begin
      fork
        wait (done);
        begin
          #(cfg.traffic_limit);
          `uvm_error("traffic_time_limit", "traffic did not finish in time")
          traffic.kill();
        end
        while (!stands_still()) #(DOWN_REST);
      join_any
      disable fork;
    end join
    foreach (p_sequencer.m_clk_checker[i]) p_sequencer.m_clk_checker[i].watch(0);
  endtask

  // One die requests the retrain and both serve it
  protected task serve_retrain(int die, ucie_retrain_seq redo, bit ask);
    redo.cfg         = cfg;
    redo.regs        = p_sequencer.regs[die];
    redo.log         = cfg.log[die];
    redo.ask         = ask;
    redo.target_rate = expected_rate();
    redo.start(p_sequencer.register_sequencer[die]);
  endtask

  // Wire breaks in a retrain, after the last step that could repair it. It
  // can be a wire that only fails at the present rate.
  protected task break_wire(int die, lanes_t broken, bit heals);
    int unsigned earlier [NUM_DIES];
    foreach (earlier[i]) earlier[i] = cfg.log[i].visits(LtsmStateDataTrainVref);
    while (cfg.log[0].visits(LtsmStateDataTrainVref) == earlier[0] ||
           cfg.log[1].visits(LtsmStateDataTrainVref) == earlier[1]) #(DOWN_LOOK);
    cfg.link_cfg[die].link_vif.open_lanes(broken);
    if (!heals) return;
    foreach (earlier[i]) earlier[i] = cfg.log[i].visits(LtsmStateSpeedIdle);
    while (cfg.log[0].visits(LtsmStateSpeedIdle) == earlier[0] &&
           cfg.log[1].visits(LtsmStateSpeedIdle) == earlier[1]) #(DOWN_LOOK);
    cfg.link_cfg[die].link_vif.open_lanes('0);
  endtask

  // Both dies take part in the training, regardless of which one starts it
  protected task serve_training(bit starts [NUM_DIES]);
    fork begin
      foreach (starts[i]) begin
        automatic int die = i;
        fork
          serve_die(die, starts[die]);
        join_none
      end
      wait fork;
    end join
  endtask

  protected task serve_die(int die, bit starts);
    ucie_trainer_seq trainer = ucie_trainer_seq::type_id::create("trainer");
    trainer.target_rate = cfg.rate;
    trainer.starts      = starts;
    start_on(die, trainer);
  endtask

  // One die's Protocol Layer requests the link down, or withdraws the request
  protected task request(int die, link_down_e wanted);
    ucie_protocol_seq seq = ucie_protocol_seq::type_id::create("seq");
    seq.wanted = wanted;
    start_on(die, seq);
  endtask

  // One die's Protocol Layer takes both dies to LinkReset or Disabled
  protected task reset_link(int die, link_down_e down_in = LinkDownReset);
    int unsigned earlier [NUM_DIES];
    bit          down;
    realtime     start = $realtime;
    foreach (earlier[i])
      earlier[i] = p_sequencer.m_down_checker[i].count(down_in);
    request(die, down_in);
    while (!down && $realtime - start < DOWN_LIMIT) begin
      #(DOWN_LOOK);
      down = 1;
      foreach (earlier[i])
        if (p_sequencer.m_down_checker[i].count(down_in) == earlier[i]) down = 0;
    end
    check_went_down(down, down_in.name());
  endtask

  // Link comes back from this state with a new start, once the last answers
  // for the link down have arrived
  protected task restart_link(int die);
    #(DOWN_REST);
    request(die, LinkDownStays);
    train_links(1);
    check_rate();
  endtask

  // Sends whole words with random data in both directions, in place of the
  // TileLink traffic
  protected task send_words();
    realtime start;
    #(WORDS_REST);
    foreach (p_sequencer.m_word_agent[i]) p_sequencer.m_word_agent[i].take_over(1);
    fork begin
      fork
        words_both_ways();
        begin
          #(WORDS_TIME);
          `uvm_error("words_time_limit", "the whole words did not finish in time")
        end
      join_any
      disable fork;
    end join
    start = $realtime;
    while ((p_sequencer.m_word_scoreboard[0].on_the_way() > 0 ||
            p_sequencer.m_word_scoreboard[1].on_the_way() > 0) &&
           $realtime - start < WORDS_LIMIT) #(DOWN_LOOK);

    // Last words still have to pass the queue to the chip clock
    #(WORDS_REST);
    foreach (p_sequencer.m_word_agent[i]) p_sequencer.m_word_agent[i].take_over(0);
  endtask

  local task words_both_ways();
    fork begin
      foreach (p_sequencer.m_word_agent[i]) begin
        automatic int die = i;
        fork
          begin
            word_traffic_seq seq = word_traffic_seq::type_id::create("seq");
            seq.start(p_sequencer.m_word_agent[die].sequencer);
          end
        join_none
      end
      wait fork;
    end join
  endtask

  // Clears the error log of a die
  protected task clear_flags(int die);
    ucie_phy_flags_seq seq = ucie_phy_flags_seq::type_id::create("seq");
    seq.only_clears = 1;
    start_on(die, seq);
  endtask

  protected task check_flags(int die, ucie_phy_flags_seq::phy_flag_e expected);
    ucie_phy_flags_seq seq = ucie_phy_flags_seq::type_id::create("seq");
    seq.expected = expected;
    start_on(die, seq);
  endtask

  // Sets the time after which one die gives up in a training step
  protected task set_training_time(int die, int unsigned cycles);
    ucie_timeout_seq seq = ucie_timeout_seq::type_id::create("seq");
    seq.use_training();
    seq.cycles = cycles;
    start_on(die, seq);
    if (!old_times.exists(die)) old_times[die] = seq.old_cycles;
    cfg.phy_port[die].fit_into(cycles * CYCLE);
  endtask

  protected task restore_training_time(int die);
    set_training_time(die, old_times[die]);
    old_times.delete(die);
  endtask

  // Returns the state in which both interfaces of a die stay after the link
  // went down in this way
  protected static function fdi_state_e rest_state(link_down_e down);
    return down == LinkDownReset ? FdiStateLinkReset : FdiStateDisabled;
  endfunction

  // Returns the maximum time from the start of a die in LinkError to its first
  // pattern. The times in LinkError and in RESET are set by registers. In RESET
  // the PHY answers two requests for a rate, the one of the reset and the one
  // of the training, and one of the four times of an answer can be a long one.
  protected function realtime start_limit(int die);
    phy_port_cfg phy = cfg.phy_port[die];
    return (cfg.link_error_cycles + cfg.reset_cycles_of(die)) * CYCLE +
           2 * (phy.long_ns + 3 * phy.short_ns) * 1ns + DOWN_REST;
  endfunction

  // Returns the cycles of a state timeout that replaces the 8 ms of the spec in
  // a short run. The longest state is one that sweeps a gated clock. It tests
  // each phase `gated_tests` times at both edge selects of the gate. A margin
  // of half this time covers the other activity in that state. With 2 phases
  // and 3 tests a sweep is 27 us, and the state may take 40 us.
  protected function int short_state_cycles();
    int      phases = GLOBAL_TAPS / cfg.phase_step_taps;
    realtime sweep  = 2 * phases * cfg.gated_tests *
                      (PATTERN_TIME + ACCESSES_TIME);
    return int'(1.5 * sweep / CYCLE);
  endfunction

  protected function fdi_state_e rdi_state(int die);
    return fdi_state_e'(cfg.phy_log_vif[die].rdi_state);
  endfunction

  // Checks the path of a retrain that a die requested or agreed to
  protected function void check_code(
    string description, int die, retrain_code_e expected, logic [2:0] sent [$]
  );
    if (sent.size() == 0 || sent[0] != expected)
      `uvm_error("retrain_code", $sformatf(
        "expected %b from %s with %s, actual %s", expected,
        ucie_env_cfg::die_name(die), description,
        sent.size() == 0 ? "none" : $sformatf("%b", sent[0])))
  endfunction

  // Checks that both interfaces of a die are in the same state
  protected function void check_states(int die, fdi_state_e expected);
    fdi_state_e fdi = p_sequencer.m_fdi_monitor[die].status;
    if (fdi != expected || rdi_state(die) != expected)
      `uvm_error("down_states", $sformatf(
        "expected FDI and RDI of %s in %s, they are in %s and %s",
        ucie_env_cfg::die_name(die), expected.name(), fdi.name(),
        rdi_state(die).name()))
  endfunction

  protected function void check_rdi(int die, fdi_state_e expected);
    if (rdi_state(die) != expected)
      `uvm_error("rdi_state_expected", $sformatf(
        "expected the RDI of %s in %s, it is in %s",
        ucie_env_cfg::die_name(die), expected.name(), rdi_state(die).name()))
  endfunction

  virtual task traffic_both_ways();
    plain_traffic();
  endtask

  local task plain_traffic();
    fork begin
      foreach (p_sequencer.request_sequencer[i]) begin
        automatic int die = i;
        fork
          begin
            tl_traffic_seq seq = tl_traffic_seq::type_id::create("seq");
            seq.num_words = num_words;
            seq.start(p_sequencer.request_sequencer[die]);
          end
        join_none
      end
      wait fork;
    end join
  endtask
endclass
