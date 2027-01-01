// Software resets the controller of one die while the link has traffic. The die
// has to report that the link went down, in its status and by the interrupt, as
// for any other end of a link. The remote isn't notified of the reset. It
// detects it by a missing answer, and then has to report the same. The new link
// is another event.
class ucie_link_event_vseq extends ucie_link_vseq;
  // Cycles of the 800 MHz clock that replace the 8 ms for an answer
  localparam int      WAIT_CYCLES = 16000;
  localparam realtime LONGEST     = 1.5 * WAIT_CYCLES * CYCLE;

  // Spec gives no time from the event to its status and its interrupt
  localparam realtime TELL_TIME = 1us;
  localparam realtime LOOK_TIME = 5ns;

  // Enough words for traffic to be in flight at the time of the reset
  localparam int      SOME_WORDS  = 64;

  // Register values before the change
  protected int unsigned old_waits [2];

  `uvm_object_utils(ucie_link_event_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    int first = $urandom_range(NUM_DIES - 1);
    fork
      start_memories();
    join_none
    bring_up_and_check();
    num_words = SOME_WORDS;
    if (links_up()) lose_link(first);
    if (links_up()) lose_link(NUM_DIES - 1 - first);
  endtask

  local task lose_link(int die);
    int other = NUM_DIES - 1 - die;
    send_traffic();
    foreach (cfg.log[i]) forget_event(i, 1, "with the link up");
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 1;
    `uvm_info("link_event_stimulus", {"software resets the Controller of ",
      ucie_env_cfg::die_name(die)}, UVM_LOW)
    start_on(die, ucie_hold_reset_seq::type_id::create("hold"));
    look_for_event(die, 0, "after the reset of its Controller");
    mask_interrupt(die);
    forget_event(die, 0, "in the reset of its Controller");

    set_waits(other, '{default: WAIT_CYCLES});
    leave_unanswered(other);
    look_for_event(other, 0, "after a request without an answer");
    forget_event(other, 0, "in LinkError");
    set_waits(other, old_waits);

    request(other, LinkDownStays);
    hold_in_reset();
    train_links(1);
    check_rate();
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 0;
    if (!check_link_up("again after a reset of one Controller")) return;
    send_traffic();
  endtask

  // Remote is in reset, so the die has to give up and go to LinkError
  protected task leave_unanswered(int die);
    realtime start = $realtime;
    request(die, LinkDownReset);
    while (rdi_state(die) != FdiStateLinkError &&
           $realtime - start < DOWN_LIMIT + LONGEST) #(LOOK_TIME);
    #(DOWN_REST);
    check_states(die, FdiStateLinkError);
  endtask

  // Adapter sends its request to the remote first and the PHY afterwards,
  // each with a separate timeout
  protected task set_waits(int die, int unsigned cycles [2]);
    foreach (cycles[i]) begin
      ucie_timeout_seq seq = ucie_timeout_seq::type_id::create("seq");
      if (i == 1) seq.use_adapter();
      seq.cycles = cycles[i];
      start_on(die, seq);
      old_waits[i] = seq.old_cycles;
    end
  endtask

  // Status and the interrupt hold until software clears them
  protected task look_for_event(int die, bit expects_link_up, string when_so);
    realtime start = $realtime;
    while (cfg.irq_vif[die].link_event !== 1'b1 && $realtime - start < TELL_TIME)
      #(LOOK_TIME);
    check_event(die, expects_link_up, 1, 1, when_so);
    #(TELL_TIME);
    check_event(die, expects_link_up, 1, 1, {when_so, " and a while later"});
  endtask

  // Status remains set without the interrupt
  protected task mask_interrupt(int die);
    ucie_link_event_seq seq = ucie_link_event_seq::type_id::create("seq");
    seq.sets_interrupt = 1;
    start_on(die, seq);
    #(TELL_TIME);
    check_event(die, 0, 1, 0, "with its interrupt not enabled");
  endtask

  // Clears the event. The link hasn't changed since, so the event must not
  // return.
  protected task forget_event(int die, bit expects_link_up, string when_so);
    ucie_link_event_seq seq = ucie_link_event_seq::type_id::create("seq");
    seq.clears         = 1;
    seq.sets_interrupt = 1;
    seq.interrupt_on   = 1;
    start_on(die, seq);
    #(TELL_TIME);
    check_event(die, expects_link_up, 0, 0, {when_so, ", cleared by software"});
  endtask

  protected task check_event(
    int die, bit expects_link_up, bit changed, bit interrupt, string when_so
  );
    ucie_link_event_seq seq = ucie_link_event_seq::type_id::create("seq");
    string event_die_name = ucie_env_cfg::die_name(die);
    start_on(die, seq);
    if (seq.link_status != expects_link_up)
      `uvm_error("event_link_status", $sformatf(
        "expected Link Status %b on %s %s, actual %b", expects_link_up, event_die_name, when_so,
        seq.link_status))
    if (seq.changed != changed)
      `uvm_error("event_changed", $sformatf(
        "expected Link Status changed %b on %s %s, actual %b", changed, event_die_name,
        when_so, seq.changed))
    if (cfg.irq_vif[die].link_event !== interrupt)
      `uvm_error("event_interrupt", $sformatf(
        "expected the Link event interrupt %b on %s %s, actual %b", interrupt,
        event_die_name, when_so, cfg.irq_vif[die].link_event))
  endtask
endclass
