// The Protocol Layer requests LinkError again just when RDI leaves LinkError
// and FDI follows. Both have to enter LinkError again, and FDI must not leave
// it because of the first stay. The critical clock is the one in which only RDI
// has left. Pulses of several lengths begin in this clock, once the pins show
// it, and others are moved clock by clock over the whole end. The request for
// Active is either held throughout, or is made for a single clock and then has
// to be repeated.
class ucie_error_twice_vseq extends ucie_link_vseq;
  localparam int      FIRST_CLOCK = -4;
  localparam int      LAST_CLOCK  = 12;
  localparam int      MAX_CLOCKS  = 12;
  localparam realtime FOLLOW_TIME = 100ns;
  localparam realtime LEAVE_LIMIT = 50us;
  localparam int      SOME_WORDS  = 64;

  // Code that requests no state
  localparam logic [3:0] NOP = '0;

  // Lengths of the pulses that begin between the exits of RDI and FDI, with 0
  // for a random one. Each is used with both forms of the request, and all of
  // them have to hit this clock at each die, or the run has no result for it.
  localparam int GAP_CLOCKS [3] = '{1, 2, 0};
  localparam int LEAST_MET      = 2 * $size(GAP_CLOCKS);

  // Time for which RDI stays in LinkError while Active is requested throughout
  local realtime stay;

  // Number of pulses that began after RDI had left LinkError and before FDI
  // had, and of those that held RDI in LinkError at the end of its time. Both
  // are counted at the pins and not from the planned time.
  local int in_gap [NUM_DIES];
  local int held   [NUM_DIES];
  local int pulses [NUM_DIES];

  `uvm_object_utils(ucie_error_twice_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    fork
      start_memories();
    join_none
    bring_up_and_check();
    num_words = SOME_WORDS;
    foreach (in_gap[i]) begin
      automatic int die = i;
      fork
        watch_ends(die);
      join_none
    end
    for (int die = 0; die < NUM_DIES; die++) if (links_up()) begin
      foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 1;
      leave_and_return(die);
      hold_in_reset();
      train_links(1);
      check_rate();
      foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 0;
      if (check_link_up("again after errors in a row")) send_traffic();
    end
    foreach (in_gap[i]) begin
      `uvm_info("error_pulse_moments", $sformatf(
        {"%0d of %0d pulses of %s began with RDI out of LinkError and FDI ",
         "still in LinkError, %0d are needed, %0d held RDI there at the end of its time"},
        in_gap[i], pulses[i], ucie_env_cfg::die_name(i), LEAST_MET, held[i]),
        UVM_LOW)
      if (in_gap[i] < LEAST_MET)
        `uvm_error("nothing_judged", $sformatf(
          "expected %0d pulses or more of %s between RDI and FDI, actual %0d",
          LEAST_MET, ucie_env_cfg::die_name(i), in_gap[i]))
    end
  endtask

  // Pulse changes on the falling edge, so a slightly later sample has the
  // value that the next rising edge samples. The shortest stay so far shows
  // when RDI would have left without the pulse.
  local task watch_ends(int die);
    virtual fdi_if fdi_vif = p_sequencer.m_fdi_monitor[die].fdi_vif;
    bit            is_in, is_up, was_up, counted;
    int age;
    int least = 0;
    forever begin
      @(negedge fdi_vif.clock);
      #(CYCLE / 4);
      is_in = rdi_state(die) == FdiStateLinkError;
      is_up = fdi_vif.error_pin === 1'b1;
      if (is_up && !was_up && !is_in && fdi_vif.state_sts === FdiStateLinkError)
        in_gap[die]++;
      if (is_in) begin
        age++;
        if (is_up && !counted && least > 0 && age > least) begin
          held[die]++;
          counted = 1;
        end
      end else begin
        if (age > 0 && (least == 0 || age < least)) least = age;
        age     = 0;
        counted = 0;
      end
      was_up = is_up;
    end
  endtask

  local task leave_and_return(int die);
    int clocks [$];
    for (int clock_count = FIRST_CLOCK; clock_count <= LAST_CLOCK; clock_count++)
        clocks.push_back(clock_count);
    clocks.shuffle();
    raise_error(die, 1);

    // First stay starts from Active and the later ones from Reset, and the
    // two differ in length
    repeat (2) begin
      measure_stay(die);
      raise_error(die, 1);
    end
    foreach (clocks[i]) meet(die, clocks[i]);
    foreach (GAP_CLOCKS[i]) begin
      meet_gap(die, GAP_CLOCKS[i], 0);
      meet_gap(die, GAP_CLOCKS[i], 1);
    end
    p_sequencer.m_fdi_monitor[die].fdi_vif.asking = 0;
  endtask

  local task raise_error(int die, int clocks);
    virtual fdi_if fdi_vif = p_sequencer.m_fdi_monitor[die].fdi_vif;
    @(negedge fdi_vif.clock);
    fdi_vif.raises_error = 1;
    repeat (clocks) @(negedge fdi_vif.clock);
    fdi_vif.raises_error = 0;
  endtask

  // Called while the die is in LinkError
  local task ask_for_active(int die, bit one_clock);
    virtual fdi_if fdi_vif = p_sequencer.m_fdi_monitor[die].fdi_vif;
    @(negedge fdi_vif.clock);
    fdi_vif.wanted = NOP;
    fdi_vif.asking = 1;
    @(negedge fdi_vif.clock);
    fdi_vif.wanted = FdiStateActive;
    if (!one_clock) return;
    @(negedge fdi_vif.clock);
    fdi_vif.wanted = NOP;
  endtask

  local task wait_rdi(int die, bit in_error);
    realtime start = $realtime;
    while ((rdi_state(die) == FdiStateLinkError) != in_error &&
           $realtime - start < LEAVE_LIMIT) #(CYCLE);
    if ((rdi_state(die) == FdiStateLinkError) != in_error)
      `uvm_error("error_twice_case", $sformatf(
        "expected RDI of %s %s LinkError within %0.0f us, it is in %s",
        ucie_env_cfg::die_name(die), in_error ? "in" : "out of",
        LEAVE_LIMIT / 1us, rdi_state(die).name()))
  endtask

  // Returns the start of the current stay, which the log records one clock
  // after the state
  local task get_entry(int die, output realtime entered);
    wait_rdi(die, 1);
    #(2 * CYCLE);
    entered = cfg.phy_log_vif[die].rdi_went_to[FdiStateLinkError];
  endtask

  local task measure_stay(int die);
    realtime entered;
    get_entry(die, entered);
    #(FOLLOW_TIME);
    ask_for_active(die, 0);
    wait_rdi(die, 0);
    stay = $realtime - entered;
    #(FOLLOW_TIME);
  endtask

  // Request lasted one clock and preceded the new error, so Active hasn't
  // been requested since
  local task stay_unasked(int die);
    #(stay + FOLLOW_TIME);
    if (rdi_state(die) != FdiStateLinkError ||
        p_sequencer.m_fdi_monitor[die].status != FdiStateLinkError)
      `uvm_error("error_twice_leaves", $sformatf(
        {"expected %s in LinkError until a new request for Active, FDI is in ",
         "%s and RDI in %s"}, ucie_env_cfg::die_name(die),
        p_sequencer.m_fdi_monitor[die].status.name(), rdi_state(die).name()))
  endtask

  // Returns the start of a stay whose end can still be hit. A stay without a
  // request to leave has exceeded its minimum time long ago, so it would end at
  // the request and not at a known time.
  local task start_stay(int die, output realtime entered);
    get_entry(die, entered);
    if ($realtime < entered + stay / 2) return;
    ask_for_active(die, 0);
    wait_rdi(die, 0);
    #(FOLLOW_TIME);
    raise_error(die, 1);
    get_entry(die, entered);
  endtask

  // Starts in LinkError and ends there again, if the pulse follows the first
  // stay
  local task meet(int die, int clock);
    int clocks    = $urandom_range(MAX_CLOCKS, 1);
    bit one_clock = $urandom_range(1);
    realtime entered, pulse;
    start_stay(die, entered);
    pulse = entered + stay + clock * CYCLE;
    ask_for_active(die, one_clock);
    if (pulse < $realtime)
      `uvm_error("error_twice_case", $sformatf(
        "expected to request Active of %s before its stay ends, %0.1f ns too late",
        ucie_env_cfg::die_name(die), ($realtime - pulse) / 1ns))
    else #(pulse - $realtime);
    raise_error(die, clocks);
    judge(die, clock > 0, one_clock, $sformatf(
      "%0d clocks, %0d from the planned end", clocks, clock));
  endtask

  // Pulse begins in the first clock in which RDI has left LinkError. FDI
  // follows at least one clock later.
  local task meet_gap(int die, int clocks, bit one_clock);
    virtual fdi_if fdi_vif = p_sequencer.m_fdi_monitor[die].fdi_vif;
    realtime       entered;
    if (clocks == 0) clocks = $urandom_range(MAX_CLOCKS, 3);
    start_stay(die, entered);
    ask_for_active(die, one_clock);

    // Injected fault. A run with it must not count as one that covered the
    // case.
    if ($test$plusargs("MISS_THE_GAP")) repeat (2) @(negedge fdi_vif.clock);
    else begin
      while (rdi_state(die) == FdiStateLinkError &&
             $realtime - entered < LEAVE_LIMIT) @(negedge fdi_vif.clock);
    end
    fdi_vif.raises_error = 1;
    repeat (clocks) @(negedge fdi_vif.clock);
    fdi_vif.raises_error = 0;
    judge(die, !$test$plusargs("MISS_THE_GAP"), one_clock, $sformatf(
      "%0d clocks from the clock in which RDI had left", clocks));
  endtask

  local task judge(int die, bit twice, bit one_clock, string description);
    fdi_state_e fdi, rdi;
    pulses[die]++;
    #(FOLLOW_TIME);
    fdi = p_sequencer.m_fdi_monitor[die].status;
    rdi = rdi_state(die);
    `uvm_info("error_twice", $sformatf(
      "a pulse of %s, Active requested %s, %s and %s", description,
      one_clock ? "for one clock" : "all the while", fdi.name(), rdi.name()),
      UVM_LOW)
    if (twice && (fdi != FdiStateLinkError || rdi != FdiStateLinkError))
      `uvm_error("error_twice", $sformatf(
        "expected FDI and RDI of %s in LinkError again, they are in %s and %s",
        ucie_env_cfg::die_name(die), fdi.name(), rdi.name()))
    if (one_clock && twice && rdi == FdiStateLinkError) stay_unasked(die);

    // Pulse during the first stay may end together with it
    if (rdi != FdiStateLinkError) raise_error(die, 1);
  endtask
endclass
