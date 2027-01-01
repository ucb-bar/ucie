// Common parts of the two-die tests
class ucie_base_vseq extends uvm_sequence;
  ucie_env_cfg cfg;

  local bit    memories_run;

  `uvm_object_utils(ucie_base_vseq)
  `uvm_declare_p_sequencer(ucie_virtual_sequencer)

  function new(string name = "");
    super.new(name);
  endfunction

  task pre_body();
    cfg = p_sequencer.cfg;
  endtask

  // Memories answer all traffic of the link until the run ends
  task start_memories();
    if (memories_run) return;
    memories_run = 1;
    foreach (p_sequencer.memory_sequencer[i]) begin
      tl_mem_seq mem = tl_mem_seq::type_id::create("mem");
      automatic int die = i;
      fork
        mem.start(p_sequencer.memory_sequencer[die]);
      join_none
    end
  endtask

  // With a gated clock the link trains twice. The first time, at the lowest
  // rate, finds the clock phase that the steps before any sweep need.
  virtual task bring_up();
    bit again = cfg.clk_mode == ClkModeGated && cfg.find_first_phase;
    bit found;
    if (again) begin
      find_first_phase(found);
      if (!found) return;
      hold_in_reset();
    end
    train_links(again);
  endtask

  // Training that has to reach the requested rate, after power up or after
  // a controller reset
  protected virtual task train_links(bit again);
    ucie_trainer_seq trainers [NUM_DIES];
    foreach (trainers[i]) begin
      trainers[i] = ucie_trainer_seq::type_id::create(
      $sformatf("trainers[%0d]", i));
      trainers[i].target_rate = cfg.rate;
    end
    run_trainers(trainers, !again);
  endtask

  // On a chip the delays can differ much from those of the models, so the link
  // may not even reach its sweep with the first phase. Both dies then start
  // again with another one, since either clock can be the cause.
  local task find_first_phase(output bit found);
    ucie_first_phase_seq                   tries    [NUM_DIES];
    ucie_trainer_seq                       trainers [NUM_DIES];
    ucie_first_phase_seq::search_outcome_e best     [NUM_DIES];
    phase_line                             line = phase_line::at_rate(Rate4);
    found = 0;
    for (int try_index = 0; try_index < cfg.start_phases && !found; try_index++) begin
      int start = cfg.init_phase_taps + try_index * line.ui() / cfg.start_phases;
      if (try_index > 0) hold_in_reset(start);
      foreach (tries[i]) begin
        tries[i] = ucie_first_phase_seq::type_id::create(
      $sformatf("tries[%0d]", i));
        trainers[i] = tries[i];
      end
      run_trainers(trainers, try_index == 0);
      found = 1;
      foreach (tries[i]) begin
        report_try(i, try_index, start, tries[i].outcome);
        if (tries[i].outcome > best[i]) best[i] = tries[i].outcome;
        if (tries[i].outcome != ucie_first_phase_seq::SearchOutcomeFound) found = 0;
      end
    end
    if (!found) foreach (best[i]) report_no_phase(i, best[i]);
  endtask

  local function void report_try(
    int die, int index, int start, ucie_first_phase_seq::search_outcome_e outcome
  );
    train_log log  = cfg.log[die];
    string    text = $sformatf("first phase, try %0d of %0d from %0d taps, %s",
                              index + 1, cfg.start_phases, start,
                              outcome.name());
    if (outcome == ucie_first_phase_seq::SearchOutcomeFound)
      text = {text, $sformatf(" at select %b, coarse phase %0d, %0d taps",
                        log.edge_sel, log.coarse_phase, log.phase_taps)};
    else text = {text, ", stopped in ", log.state().name()};
    log.settings.push_back(text);
    `uvm_info("first_phase", {ucie_env_cfg::die_name(die), " ", text}, UVM_LOW)
  endfunction

  // Search that never ran gives no information about the clock's eye, so it
  // is reported separately from a search without a result
  local function void report_no_phase(
    int die, ucie_first_phase_seq::search_outcome_e best
  );
    string name = ucie_env_cfg::die_name(die);
    case (best)
      ucie_first_phase_seq::SearchOutcomeNeverSwept:
        `uvm_error("search_not_started", $sformatf(
          "%s never got as far as its clock sweep from any of %0d start phases",
          name, cfg.start_phases))
      ucie_first_phase_seq::SearchOutcomeNothingPassed:
        `uvm_error("search_empty", $sformatf(
          "%s swept its clock at the lowest rate and no phase passed", name))
      ucie_first_phase_seq::SearchOutcomeNoEdge:
        `uvm_error("search_no_edge", $sformatf(
          "%s swept its clock at the lowest rate and every phase passed", name))
      ucie_first_phase_seq::SearchOutcomeNoLink:
        `uvm_error("search_no_link", $sformatf(
          "%s found a clock phase, but no link came up on it", name))
      default:
        `uvm_info("first_phase", {name, " found a phase, the remote did not"},
                  UVM_LOW)
    endcase
  endfunction

  // Runs one trainer on each die. After power up the dies start with a random
  // time offset, as two real ones would. The outer fork excludes background
  // processes of a sequence from the wait.
  protected task run_trainers(
    ucie_trainer_seq trainers [NUM_DIES], bit power_up
  );
    fork begin
      foreach (trainers[i]) begin
        automatic int die = i;
        fork
          if (power_up) begin
            ucie_die_bringup_seq seq =
              ucie_die_bringup_seq::type_id::create("seq");
            seq.trainer = trainers[die];
            #($urandom_range(100, 0) * 1ns);
            start_on(die, seq);
          end else start_on(die, trainers[die]);
        join_none
      end
      wait fork;
    end join
  endtask

  // Reset can cut a message that is still on the sideband, so it is
  // reported to the checks of whole packets
  protected task hold_in_reset(int start_phase = -1);
    foreach (cfg.link_cfg[i]) cfg.link_cfg[i].start_cut();
    fork begin
      foreach (p_sequencer.register_sequencer[i]) begin
        automatic int die = i;
        fork
          begin
            ucie_hold_reset_seq seq =
              ucie_hold_reset_seq::type_id::create("seq");
            seq.start_phase = start_phase;
            start_on(die, seq);
          end
        join_none
      end
      wait fork;
    end join
    foreach (cfg.link_cfg[i]) cfg.link_cfg[i].end_cut();
    if (cfg.fresh_credits) start_credits_again();
  endtask

  // Called for every controller reset, but not for any other end of a link. A
  // test with another end therefore stops if credits are lost there as well.
  // The counts must not change while a request is pending.
  protected task start_credits_again();
    foreach (p_sequencer.m_flow_checker[i])
      if (p_sequencer.m_flow_checker[i].score.outstanding() > 0) begin
        `uvm_info("credits_after_reset", $sformatf(
          "without new traffic, %s has %0d requests open", ucie_env_cfg::die_name(i),
          p_sequencer.m_flow_checker[i].score.outstanding()), UVM_LOW)
        return;
      end
    for (int die = 0; die < NUM_DIES; die++)
      start_on(die, ucie_fresh_credits_seq::type_id::create("credits"));
  endtask

  protected task start_on(int die, ucie_sw_seq seq);
    seq.cfg  = cfg;
    seq.regs = p_sequencer.regs[die];
    seq.log  = cfg.log[die];
    seq.start(p_sequencer.register_sequencer[die]);
  endtask

  function bit links_up();
    foreach (cfg.log[i]) if (!cfg.log[i].link_up) return 0;
    return 1;
  endfunction

  // Used by every test that brings the link up again
  protected function bit check_link_up(string description);
    if (!links_up())
      `uvm_error("link_not_up", $sformatf(
        "expected the link up %s, the dies are in %s and %s", description,
        cfg.log[0].state().name(), cfg.log[1].state().name()))
    return links_up();
  endfunction

  virtual function rate_e expected_rate();
    return cfg.rate;
  endfunction

  // Checks the status register of a link that is up. Its width has to be the
  // one that the dies agreed on by their messages.
  function void check_rate();
    int gts = rate_gts(expected_rate());
    foreach (cfg.log[i]) if (cfg.log[i].link_up) begin
      train_log log   = cfg.log[i];
      int       lanes = $countones(log.tx_lanes());

      // Codes start at 4 Lanes
      int       code  = $clog2(lanes / 4);
      if (log.link_rate_gts != gts)
        `uvm_error("link_rate", $sformatf(
          "%s expected %0d GT/s, actual %0d GT/s", log.get_name(), gts,
          log.link_rate_gts))
      if (log.link_width_code != code)
        `uvm_error("link_width_code_value", $sformatf(
          "%s expected width code %0d for %0d Lanes, actual %0d", log.get_name(),
          code, lanes, log.link_width_code))
    end
  endfunction

  // For a test that checks the width of every link itself, because Lanes fail
  // or are dropped for other reasons than an open wire
  protected function void judge_width_here(bit enable = 1);
    foreach (cfg.link_cfg[i]) cfg.link_cfg[i].link_vif.width_by_test = enable;
  endfunction
endclass
