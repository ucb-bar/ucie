// Checks at the end of a run that every checker is enabled again and that both
// dies are in Active. A test that breaks the link disables some checkers, and
// without this check a missing enable would leave the rest of the run unjudged.
// Also checks that whole words and register accesses were compared in both
// directions since the last disturbance of the link. The disturbance is read
// from the signals and not reported by the test.
class end_checker extends uvm_component;
  ucie_env_cfg   cfg;
  virtual fdi_if fdi_vif [NUM_DIES];

  // Index i holds the checker for what die i sends or requests
  tl_scoreboard      score         [NUM_DIES];
  word_scoreboard    word_score    [NUM_DIES];
  reg_access_checker m_reg_checker [NUM_DIES];

  // Checkers that a test can disable
  link_down_checker m_down_checker  [NUM_DIES];
  recal_checker     m_recal_checker [NUM_DIES];
  pm_checker        m_pm_checker    [NUM_DIES];
  unheard_checker   unheard         [NUM_DIES];

  local int unsigned words_before    [NUM_DIES];
  local int unsigned accesses_before [NUM_DIES];
  local int unsigned disturbed;
  local string       last_cause = "the start of the run";
  local realtime     last_time;

  `uvm_component_utils(end_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  task run_phase(uvm_phase phase);
    foreach (fdi_vif[i]) begin
      automatic int die = i;
      fork
        watch_states(die);
        watch_reset(die);
        watch_wires(die);
      join_none
    end
  endtask

  // Data that arrives while the link goes down still belongs to the time
  // before, so the count also restarts with the link
  local task watch_states(int die);
    logic [3:0] state = '0;
    forever begin
      @(posedge fdi_vif[die].clock);
      if (fdi_vif[die].state_sts === state) continue;
      if (fdi_vif[die].state_sts === FdiStateActive && state !== FdiStatePmnak)
        start_count();
      state = fdi_vif[die].state_sts;
      if (state inside {FdiStateRetrain, FdiStateLinkReset, FdiStateDisabled,
                        FdiStateLinkError})
        note($sformatf("%s of %s", fdi_vif[die].name_of(state),
                       ucie_env_cfg::die_name(die)));
    end
  endtask

  local task watch_reset(int die);
    virtual phy_log_if phy_log_vif = cfg.phy_log_vif[die];
    forever begin
      @(posedge phy_log_vif.reset);
      note({"a reset of ", ucie_env_cfg::die_name(die)});
    end
  endtask

  // Triggers when a test begins to disturb the wires and when it stops
  local task watch_wires(int die);
    virtual link_if link_vif = cfg.link_cfg[die].link_vif;
    forever begin
      @(link_vif.broken or link_vif.noise or link_vif.noise_valid or link_vif.skip_clk or
        link_vif.skip_track or link_vif.stop_clk or link_vif.extra_left or
        link_vif.extra_made or link_vif.cut_valid or
        link_vif.loose_valid or link_vif.sb_dead or link_vif.sb_lose or
        link_vif.sb_dropped or link_vif.sb_edits_made);
      note({"the test on the wires of ", ucie_env_cfg::die_name(die)});
    end
  endtask

  local function void note(string cause);
    disturbed++;
    last_cause = cause;
    last_time  = $realtime;
    start_count();
  endfunction

  local function void start_count();
    foreach (score[i]) begin
      words_before[i]    = words(i);
      accesses_before[i] = m_reg_checker[i].judged;
    end
  endfunction

  local function int unsigned words(int die);
    return score[die].words_checked + word_score[die].words_checked;
  endfunction

  function bit links_active();
    foreach (fdi_vif[i]) if (fdi_vif[i].state_sts !== FdiStateActive) return 0;
    return 1;
  endfunction

  function bit words_judged();
    foreach (score[i]) if (words(i) == words_before[i]) return 0;
    return 1;
  endfunction

  function bit accesses_judged();
    foreach (m_reg_checker[i]) if (m_reg_checker[i].judged == accesses_before[i]) return 0;
    return 1;
  endfunction

  function string left_on();
    string text = "";
    foreach (m_down_checker[i]) begin
      train_log       log           = cfg.log[i];
      virtual link_if link_vif      = cfg.link_cfg[i].link_vif;
      string          still_enabled = "";
      if (m_down_checker[i].link_error_ok) still_enabled = {still_enabled, " link_error_ok"};
      if (m_down_checker[i].in_race)       still_enabled = {still_enabled, " in_race"};
      if (m_down_checker[i].bench_asks)    still_enabled = {still_enabled, " bench_asks"};
      if (m_down_checker[i].bench_delays)  still_enabled = {still_enabled, " bench_delays"};
      if (m_down_checker[i].bench_stalls || m_pm_checker[i].bench_stalls)
        still_enabled = {still_enabled, " bench_stalls"};
      if (m_recal_checker[i].is_cut())     still_enabled = {still_enabled, " recal cut"};
      if (m_pm_checker[i].asks_on_rdi)     still_enabled = {still_enabled, " asks_on_rdi"};
      if (unheard[i].unasked != "")  still_enabled = {still_enabled, " unasked"};
      if (word_score[i].may_be_lost() || score[i].may_be_lost())
        still_enabled = {still_enabled, " may_lose"};
      if (m_reg_checker[i].edited != 0)    still_enabled = {still_enabled, " edited"};
      if (m_reg_checker[i].injected.size() > 0) still_enabled = {still_enabled, " injected"};
      if (log.taken_down)            still_enabled = {still_enabled, " taken_down"};
      if (log.cut_off)               still_enabled = {still_enabled, " cut_off"};
      if (log.offer_changed)         still_enabled = {still_enabled, " offer_changed"};
      if (log.stuck != 0)            still_enabled = {still_enabled, " stuck"};
      if (cfg.debug_test[i].runs)    still_enabled = {still_enabled, " debug_test"};
      if (cfg.link_cfg[i].is_cut())  still_enabled = {still_enabled, " start_cut"};
      if (cfg.link_cfg[i].wrong_by_test > 0) still_enabled = {still_enabled, " wrong_by_test"};
      if (link_vif.width_by_test)       still_enabled = {still_enabled, " width_by_test"};
      if (link_vif.cut_wanted || link_vif.cut_valid) still_enabled = {still_enabled, " cut"};
      if (link_vif.noise != 0 || link_vif.noise_valid) still_enabled = {still_enabled, " noise"};
      if (link_vif.skip_clk || link_vif.skip_track || link_vif.stop_clk ||
          link_vif.extra_left > 0)
        still_enabled = {still_enabled, " clock"};
      if (link_vif.sb_dead)             still_enabled = {still_enabled, " sb_dead"};
      if (link_vif.sb_relay)            still_enabled = {still_enabled, " sb_relay"};
      if (link_vif.sb_edits_asked != link_vif.sb_edits_made) still_enabled = {still_enabled,
          " sb_edit"};
      if (cfg.cut_valid)             still_enabled = {still_enabled, " cut_valid"};
      if (still_enabled != "") text = {text, " ", ucie_env_cfg::die_name(i), ":", still_enabled};
    end
    return text;
  endfunction

  local function string counts();
    return $sformatf(
      "%0d and %0d words, %0d and %0d register accesses",
      words(0) - words_before[0], words(1) - words_before[1],
      m_reg_checker[0].judged - accesses_before[0],
      m_reg_checker[1].judged - accesses_before[1]);
  endfunction

  // Called at the end of the test itself and at the end of the run
  function void tell(string id);
    string still_enabled = left_on();
    `uvm_info(id, $sformatf(
      {"%s from die A and die B checked since the link was up after the last ",
       "of %0d disturbances, %s at %0.3f us, FDI in %s and %s%s"}, counts(),
      disturbed, last_cause, last_time / 1us,
      fdi_vif[0].name_of(fdi_vif[0].state_sts), fdi_vif[1].name_of(fdi_vif[1].state_sts),
      still_enabled == "" ? "" : {", still active:", still_enabled}), UVM_LOW)
  endfunction

  // Called last by the test, once every other checker has reported. A run that
  // has already failed doesn't have to end cleanly.
  function void judge(bit failed);
    string still_enabled = left_on();
    tell("RUN_END");
    if (failed) return;
    if (!links_active())
      `uvm_error("end_link_down", $sformatf(
        "expected both dies in Active at the end of the run, FDI is in %s, %s",
        fdi_vif[0].name_of(fdi_vif[0].state_sts), fdi_vif[1].name_of(fdi_vif[1].state_sts)))
    if (!words_judged() || !accesses_judged())
      `uvm_error("end_not_judged", $sformatf(
        "expected words and accesses both ways after %s, actual %s", last_cause,
        counts()))
    if (still_enabled != "")
      `uvm_error("end_switch_on", $sformatf(
        "expected every checker to check again at the end, still active:%s", still_enabled))
  endfunction
endclass
