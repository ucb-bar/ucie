// Clock of a remote has one more rising edge after the postamble before it
// parks high, on an active link with traffic in both directions. The spec
// defines a fixed number of cycles there, so such a remote violates it and may
// cause a Retrain. Even so no wrong word may arrive, no word may be lost
// without an error on RDI, and the link has to come back. The status that
// software reads is logged. A clock that never stops has no park, so the link
// must not be affected. With +NO_EXTRA_CYCLES the remote follows the spec, for
// a fault that causes a Retrain without these cycles.
class ucie_extra_cycle_vseq extends ucie_link_vseq;
  localparam realtime LOOK_TIME  = 1ns;

  // Number of traffic frames ahead of the first extra cycle. A word has four.
  localparam int FIRST      = 40;
  localparam int LAST       = 400;
  localparam int NUM_WORDS  = 400;
  localparam int SOME_WORDS = 64;

  // Number of consecutive high parks with an extra cycle. Four of them make a
  // whole frame.
  localparam int      PARKS []   = '{1, 4};

  local bit          traffic_done;
  local int unsigned retrains;

  // Totals of the whole run, for a clock that parks
  local int unsigned all_retrains;
  local int unsigned all_lost;

  `uvm_object_utils(ucie_extra_cycle_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    fork
      start_memories();
    join_none
    bring_up_and_check();
    if (!links_up()) return;
    num_words = SOME_WORDS;
    foreach (PARKS[i])
      for (int from = 0; from < NUM_DIES && links_up(); from++)
        spoil_parks(from, PARKS[i]);
    if (links_up()) send_traffic();
    if (all_retrains > 0 || all_lost > 0)
      `uvm_error("extra_cycle_cost", $sformatf(
        {"expected a cycle too many ahead of a high park to cost nothing, got ",
         "%0d retrains and %0d words lost"}, all_retrains, all_lost))
  endtask

  local task spoil_parks(int from, int parks);
    virtual link_if link_vif   = cfg.link_cfg[from].link_vif;
    int             remote_die = NUM_DIES - 1 - from;
    bit             runs       = cfg.clock_of(from) == ClkModeRunning;
    bit             keeps      = $test$plusargs("NO_EXTRA_CYCLES");
    int unsigned    made       = link_vif.extra_made;
    int unsigned    rdi        = cfg.phy_log_vif[remote_die].rdi_errors;
    int unsigned    fdi        = p_sequencer.m_fdi_monitor[remote_die].fdi_vif.errors;
    int unsigned    other      = cfg.phy_log_vif[from].rdi_errors;
    int unsigned    lost, places;
    string          description  = $sformatf("a cycle too many at %0d parks of %s",
                                      parks, ucie_env_cfg::die_name(from));
    #(WORDS_REST);
    foreach (p_sequencer.m_word_agent[i]) p_sequencer.m_word_agent[i].take_over(1);
    if (!runs) p_sequencer.m_word_scoreboard[from].allow_loss(1);
    traffic_done      = 0;
    retrains          = 0;
    link_vif.extra_ui = 1000.0 / rate_gts(expected_rate()) * 1ps;
    fork
      begin
        fork
          send_some(0);
          send_some(1);
        join
        traffic_done = 1;
      end
      follow(from, keeps ? 0 : parks);
    join
    #(WORDS_LIMIT);
    if (!runs) p_sequencer.m_word_scoreboard[from].end_loss(lost, places);
    foreach (p_sequencer.m_word_agent[i]) p_sequencer.m_word_agent[i].take_over(0);
    made  = link_vif.extra_made - made;
    rdi   = cfg.phy_log_vif[remote_die].rdi_errors - rdi;
    fdi   = p_sequencer.m_fdi_monitor[remote_die].fdi_vif.errors - fdi;
    other = cfg.phy_log_vif[from].rdi_errors - other;
    `uvm_info("extra_cycle", $sformatf(
      {"%s: %0d made, pl_error %0d times on the far RDI, %0d on its FDI and ",
       "%0d on the near RDI, %0d retrains, %0d words lost in %0d places"},
      description, made, rdi, fdi, other, retrains, lost, places), UVM_LOW)
    if (runs || keeps ? made != 0 : made == 0 || made > parks)
      `uvm_error("extra_cycle_case", $sformatf(
        "expected %s of them with %s, actual %0d",
        runs || keeps ? "none" : "one at least", description, made))
    if (!runs) begin
      all_retrains += retrains;
      all_lost     += lost;
    end
    if (lost > 0 && rdi == 0)
      `uvm_error("extra_cycle_loss_reported", $sformatf(
        "expected pl_error with %0d words lost, actual none with %s", lost, description))
    if (runs && (rdi > 0 || other > 0 || retrains > 0))
      `uvm_error("extra_cycle_harmless_on_running_clock", $sformatf(
        "expected nothing to happen to a clock that never stops with %s", description))
    void'(check_link_up({"again after ", description}));
    check_rate();
    for (int die = 0; die < NUM_DIES; die++) read_errors(die, description);
  endtask

  local task send_some(int die);
    word_traffic_seq seq = word_traffic_seq::type_id::create("seq");
    seq.bits_alone   = 0;
    seq.random_words = NUM_WORDS;
    seq.start(p_sequencer.m_word_agent[die].sequencer);
  endtask

  // Adds the cycles to the parks, and serves each Retrain that follows. In
  // training the clock has another rate and is idle for other reasons, so the
  // remaining parks wait until the link is active again.
  local task follow(int from, int parks);
    virtual link_if link_vif = cfg.link_cfg[from].link_vif;
    int unsigned    waiting;
    int unsigned    earlier [NUM_DIES];
    foreach (earlier[i]) earlier[i] = cfg.log[i].visits(LtsmStatePhyRetrain);
    repeat ($urandom_range(LAST, FIRST)) @(posedge link_vif.tx_valid);
    link_vif.extra_left = parks;
    while (!traffic_done || leaves(earlier)) begin
      #(LOOK_TIME);
      if (cfg.log[from].state() != LtsmStateActive || leaves(earlier)) begin
        waiting         += link_vif.extra_left;
        link_vif.extra_left = 0;
      end
      if (leaves(earlier)) begin
        fork
          serve_retrain(0, ucie_retrain_seq::type_id::create("redo"), 0);
          serve_retrain(1, ucie_retrain_seq::type_id::create("redo"), 0);
        join
        retrains++;
        if (!links_up()) break;
        link_vif.extra_left = waiting;
        waiting             = 0;
      end
    end
    link_vif.extra_left = 0;
  endtask

  local function bit leaves(int unsigned earlier [NUM_DIES]);
    foreach (earlier[i])
      if (cfg.log[i].visits(LtsmStatePhyRetrain) > earlier[i] + retrains) return 1;
    return 0;
  endfunction

  local task read_errors(int die, string description);
    ucie_error_status_seq errors =
      ucie_error_status_seq::type_id::create("errors");
    start_on(die, errors);
    `uvm_info("extra_cycle", $sformatf(
      "%s reports uncorrectable errors 0x%0h and correctable ones 0x%0h after %s",
      ucie_env_cfg::die_name(die), errors.uncorrectable, errors.correctable,
      description), UVM_LOW)
  endtask
endclass
