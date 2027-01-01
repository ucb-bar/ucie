// One die starts a training and its remote never does. The die alternately
// sends its pattern and stays silent, and gives up after 8 ms. The times are
// the reset values of its registers, unless the run sets a shorter one. After
// that the two dies have to train as usual. In the part "found" the remote
// starts while the die is low.
class ucie_alone_vseq extends ucie_link_vseq;
  localparam realtime SB_CYCLE    = 1.25ns;
  localparam int      SPEC_CYCLES = 6_400_000;
  localparam realtime LOOK_TIME   = 100ns;
  localparam int      TURNS       = 4;
  localparam realtime LOW_TIME    = 1ms;

  // Longer than any gap in the pattern
  localparam realtime IS_LOW      = 5us;

  // Wait in microseconds, well below the low time of 1 ms
  localparam int      MOST_IN_LOW = 500;
  localparam realtime FOLLOW_TIME = 1us;

  // Die counts from its entry into the state, and its pattern appears
  // slightly later
  localparam realtime START_SHOWS = 1us;

  // Spec allows no phase shorter than 1 ms. The upper limit of 1.5 times
  // this value is chosen by the testbench.
  localparam real     MOST        = 1.5;

  int unsigned cycles = SPEC_CYCLES;

  `uvm_object_utils(ucie_alone_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    bit shorter = $value$plusargs("ALONE_CYCLES=%d", cycles);
    int die     = $urandom_range(NUM_DIES - 1);
    fork
      start_memories();
    join_none
    bring_up_and_check();
    if (!links_up()) return;
    hold_in_reset();

    // PHY draws the time of its answer as soon as the die leaves reset
    if (shorter) cfg.phy_port[die].fit_into(cycles * CYCLE);
    start_on(die, ucie_leave_reset_seq::type_id::create("leave"));
    #(FOLLOW_TIME);
    if (cfg.wants_only("found")) begin
      come_in_low(die);
      return;
    end
    if (shorter) set_training_time(die, cycles);
    p_sequencer.m_down_checker[die].link_error_ok = 1;
    try_alone(die);
    if (p_sequencer.m_start_checker[die].ended_whole()) stay_low(die);
    check_flags(die, ucie_phy_flags_seq::PhyFlagStateTimeout);
    check_flags(NUM_DIES - 1 - die, ucie_phy_flags_seq::PhyFlagNone);
    if (shorter) restore_training_time(die);
    p_sequencer.m_down_checker[die].link_error_ok = 0;
    hold_in_reset();
    train_links(1);
    check_rate();
    if (links_up()) send_traffic();
  endtask

  // Timeout ends the last low time slightly early. The wires must not show
  // a pattern before the full low time would have ended
  local task stay_low(int die);
    virtual link_if link_vif = cfg.link_cfg[die].link_vif;
    realtime        over     = p_sequencer.m_start_checker[die].low_since() + LOW_TIME;
    bit             moved;

    // Runs in a separate process, as the memories of the dies have to continue
    fork begin
      fork
        begin
          @(link_vif.tx_sb_clk or link_vif.tx_sb_data);
          moved = 1;
        end
        if ($realtime < over) #(over - $realtime);
      join_any
      disable fork;
    end join
    if (moved)
      `uvm_error("alone_moves", $sformatf(
        {"expected the sideband of %s low for 1 ms after its last pattern, ",
         "it moved after %0.3f us"}, ucie_env_cfg::die_name(die),
        ($realtime - over + LOW_TIME) / 1us))
  endtask

  // Die sends no message, so the log of its training doesn't advance. The
  // start is detected by its pattern and the end on RDI.
  local task try_alone(int die);
    virtual link_if link_vif = cfg.link_cfg[die].link_vif;
    realtime        limit    = cycles * SB_CYCLE;
    realtime        asked    = $realtime;
    realtime        began, waited;
    int unsigned    whole;
    fork
      start_on(die, ucie_start_seq::type_id::create("start"));
      begin
        fork
          @(posedge link_vif.tx_sb_clk);
          #(start_limit(die));
        join_any
        disable fork;
        began = $realtime;
        if (began - asked >= start_limit(die))
          `uvm_error("alone_start", $sformatf(
            "expected the pattern of %s within %0.0f us of its start",
            ucie_env_cfg::die_name(die), start_limit(die) / 1us))
      end
    join
    while (rdi_state(die) != FdiStateLinkError &&
           $realtime - began < MOST * limit) #(LOOK_TIME);
    waited = $realtime - began;
    whole  = p_sequencer.m_start_checker[die].whole_stretches();
    `uvm_info("lone_die", $sformatf(
      {"%s had no remote for %0.3f us from its pattern to LinkError, sent %0d ",
       "stretches of 1 ms, and was low for %0.3f us at the end"},
      ucie_env_cfg::die_name(die), waited / 1us, whole,
      ($realtime - p_sequencer.m_start_checker[die].low_since()) / 1us), UVM_LOW)
    if (cycles == SPEC_CYCLES && whole != TURNS)
      `uvm_error("alone_stretches", $sformatf(
        "expected %0d stretches of the pattern of 1 ms each, actual %0d", TURNS,
        whole))
    if (rdi_state(die) != FdiStateLinkError || waited < limit - START_SHOWS)
      `uvm_error("alone_timeout", $sformatf(
        "expected LinkError after %0.3f us in SBINIT without a remote, actual %s at %0.3f",
        limit / 1us, rdi_state(die).name(), waited / 1us))
  endtask

  // Remote starts during the low time of the die, long before that time
  // ends
  local task come_in_low(int die);
    virtual link_if link_vif = cfg.link_cfg[die].link_vif;
    realtime        last_edge;
    start_on(die, ucie_start_seq::type_id::create("start"));
    @(posedge link_vif.tx_sb_clk);
    last_edge = $realtime;
    fork begin
      fork
        forever begin
          @(posedge link_vif.tx_sb_clk);
          last_edge = $realtime;
        end
        while ($realtime - last_edge < IS_LOW) #(LOOK_TIME);
      join_any
      disable fork;
    end join
    #($urandom_range(MOST_IN_LOW) * 1us);
    `uvm_info("lone_die", $sformatf(
      "the remote of %s starts %0.3f us into its low",
      ucie_env_cfg::die_name(die), ($realtime - last_edge) / 1us), UVM_LOW)
    train_links(1);
    check_rate();
    if (links_up()) send_traffic();
    if (p_sequencer.m_start_checker[die].found_in_low() == 0)
      `uvm_error("alone_finds", {"expected ", ucie_env_cfg::die_name(die),
                           " to find the pattern while it is low"})
  endtask
endclass
