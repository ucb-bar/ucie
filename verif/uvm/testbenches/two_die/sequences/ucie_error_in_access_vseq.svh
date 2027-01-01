// One die requests LinkError while the answer to its own mailbox access is in
// flight. An answer that was complete on RDI while the link was still active is
// valid, so software has to be able to read it. If the end of the link cuts the
// answer short, the access ends as refused, not as a timeout.
class ucie_error_in_access_vseq extends ucie_mailbox_vseq;
  // Request is sent this long after the access starts, in steps of one
  // clock. At the first step the answer arrives much later, and at the last
  // step it arrived long before.
  localparam realtime STEP       = CYCLE;
  localparam int      LAST_STEP  = 2048;
  localparam int      STEPS_NEAR = 5;

  // Software polls the mailbox only once, so its port is free for the request
  // at any time
  localparam realtime LOOKS_AFTER   = 8us;
  localparam realtime ERROR_TIME    = 12us;
  localparam int      SOME_ACCESSES = 4;

  local int unsigned whole;
  local int unsigned cut_short;

  `uvm_object_utils(ucie_error_in_access_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    fork
      start_memories();
    join_none
    bring_up_and_check();
    for (int die = 0; die < NUM_DIES && links_up(); die++) meet_the_answer(die);
    if (links_up()) send_traffic();
  endtask

  // After all these ends the mailboxes still have to work
  protected virtual task use_every_way();
    for (int i = 0; i < NUM_DIES; i++) begin
      ucie_mailbox_seq mailbox =
        new_mailbox(i, ucie_mailbox_seq::MailboxPollAlways);
      mailbox.accesses = SOME_ACCESSES;
      start_on(i, mailbox);
    end
  endtask

  // Finds the step from which on the answer arrives in time, and then tries
  // each step near it
  local task meet_the_answer(int die);
    int low  = 0;
    int high = LAST_STEP;
    bit there;
    whole     = 0;
    cut_short = 0;
    while (high - low > 1 && links_up()) begin
      int middle = (low + high) / 2;
      raise_at(die, middle, there);
      if (there) high = middle;
      else low = middle;
    end
    for (int step_index = high - STEPS_NEAR; step_index < high + STEPS_NEAR && links_up();
        step_index++)
      raise_at(die, step_index, there);
    `uvm_info("error_in_access", $sformatf(
      {"LinkError of %s from %0d clocks after an access on meets a whole ",
       "answer, %0d answers were whole and %0d cut short"},
      ucie_env_cfg::die_name(die), high, whole, cut_short), UVM_LOW)
    if (whole == 0 || cut_short == 0)
      `uvm_error("error_in_access_case",
        "expected answers ahead of the end of the link and after it")
  endtask

  local task raise_at(int die, int step, output bit there);
    ucie_mailbox_seq   read        = new_mailbox(die, ucie_mailbox_seq::MailboxPollOnce);
    ucie_protocol_seq  error       = ucie_protocol_seq::type_id::create("error");
    ucie_status_seq    status      = ucie_status_seq::type_id::create("status");
    virtual phy_log_if phy_log_vif = cfg.phy_log_vif[die];
    int unsigned       earlier     = phy_log_vif.completions;
    read.accesses    = 1;
    read.only_reads  = 1;
    read.only_wide   = 1;
    read.may_be_lost = 1;
    read.limit       = LOOKS_AFTER;
    error.error      = 1;
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 1;
    fork
      start_on(die, read);
      begin
        wait (read.started > 0);
        #(step * STEP);
        start_on(die, error);
      end
    join
    there = phy_log_vif.completions != earlier && phy_log_vif.whole_in_active;
    if (there) whole++;
    else cut_short++;
    start_on(die, status);
    check_end(die, step, there, read, status);
    p_sequencer.m_reg_checker[die].forget_all();
    come_back();
  endtask

  local function void check_end(
    int die, int step, bit there, ucie_mailbox_seq read, ucie_status_seq status
  );
    string when_asked = $sformatf("with LinkError %0d clocks after it started",
                                  step);
    if (read.hangs)
      `uvm_error("error_access_stuck", $sformatf(
        "expected the access of %s to end %s, it hangs",
        ucie_env_cfg::die_name(die), when_asked))
    if (there && (read.ended_as != ucie_mailbox_seq::MailboxStatusSuccess ||
                  read.got !== read.expected))
      `uvm_error("error_access_answer", $sformatf(
        {"expected the answer that was whole before the link of %s went down, ",
         "0x%0h, %s, actual 0x%0h with status %s"}, ucie_env_cfg::die_name(die),
        read.expected, when_asked, read.got, read.ended_as.name()))
    if (!there && read.ended_as != ucie_mailbox_seq::MailboxStatusUnsupported)
      `uvm_error("error_access_cut", $sformatf(
        "expected an unanswered access of %s to end as refused %s, actual %s",
        ucie_env_cfg::die_name(die), when_asked, read.ended_as.name()))
    if (status.timed_out)
      `uvm_error("error_access_timeout", $sformatf(
        "expected no Adapter Timeout of %s %s, actual one",
        ucie_env_cfg::die_name(die), when_asked))
  endfunction

  local task come_back();
    #(ERROR_TIME);
    for (int i = 0; i < NUM_DIES; i++) request(i, LinkDownStays);
    #(ERROR_TIME);
    train_links(1);
    check_rate();
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 0;
    void'(check_link_up("again after LinkError"));
  endtask
endclass
