// Die B's answers are held back on the sideband, so that die A's accesses end
// by their own timeout. Each answer still arrives later, and must never be used
// as the answer to a newer access.
class ucie_mailbox_timeout_vseq extends ucie_mailbox_vseq;
  localparam realtime CYCLE = 1250ps;

  // Reset value of the timeout, and a short one
  localparam int unsigned SPEC_CYCLES  = 6400000;
  localparam int unsigned SHORT_CYCLES = 4000;

  // Time until software reads the end, including the transfer of the request
  localparam realtime     SLACK        = 1us;

  // Time for which an access without a timeout is observed
  localparam realtime PATIENCE     = 30us;
  localparam realtime PENDING_TIME = 2us;

  // Code in Header Log 2 for the Adapter's timeout
  localparam logic [3:0] REMOTE_ACCESS = 4'b0111;

  `uvm_object_utils(ucie_mailbox_timeout_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  protected virtual task use_every_way();
    if (runs("late"))    answer_late();
    if (runs("rewrite")) begin
      rewrite(SHORT_CYCLES);
      rewrite(0);
    end
    if (runs("spec"))    time_out(SPEC_CYCLES, 1);
  endtask

  // Last timeout takes the link down, so it has to be the last part
  task body();
    super.body();
    if (runs("in_a_row") && links_up()) reach_threshold();
  endtask

  local task set_timeout(int unsigned cycles);
    ucie_timeout_seq seq = ucie_timeout_seq::type_id::create("seq");
    seq.use_adapter();
    seq.cycles = cycles;
    start_on(0, seq);
  endtask

  local function void hold_answers(bit enable);
    if (enable) cfg.link_cfg[1].link_vif.hold_packets();
    else cfg.link_cfg[1].link_vif.release_packets();
  endfunction

  local function ucie_mailbox_seq new_access(realtime limit);
    ucie_mailbox_seq access = new_mailbox(0, ucie_mailbox_seq::MailboxPollSeldom);
    access.accesses    = 1;
    access.max_rest_ns = SLACK / 4 / 1ns;
    access.limit       = limit;
    access.may_be_lost = 1;
    return access;
  endfunction

  // One access without an answer in time, with fewer timeouts than the
  // threshold
  local task time_out(int unsigned cycles, bit answers_after);
    realtime         wanted = cycles * CYCLE;
    ucie_mailbox_seq access = new_access(wanted + SLACK);
    hold_answers(1);
    start_on(0, access);
    if (answers_after) hold_answers(0);
    `uvm_info("mailbox_access", $sformatf(
      "an access without an answer ended after %0.2f us with status %s",
      access.took / 1us, access.ended_as.name()), UVM_LOW)
    check_end(access, wanted);
    check_errors(0);
  endtask

  local function void check_end(ucie_mailbox_seq access, realtime wanted);
    if (access.hangs || access.took < wanted)
      `uvm_error("reg_timeout_time", $sformatf(
        "expected the access to end after %0.2f us, it %s after %0.2f us",
        wanted / 1us, access.hangs ? "still waits" : "ended",
        access.took / 1us))
    else if (access.ended_as != ucie_mailbox_seq::MailboxStatusUnsupported)
      `uvm_error("reg_timeout_status", $sformatf(
        "expected Unsupported Request after a timeout, got status %s",
        access.ended_as.name()))
  endfunction

  local task check_errors(bit timed_out);
    ucie_status_seq seq = ucie_status_seq::type_id::create("seq");
    start_on(0, seq);
    if (seq.timed_out != timed_out ||
        timed_out && seq.reason != REMOTE_ACCESS)
      `uvm_error("reg_timeout_bit", $sformatf(
        {"expected the Adapter Timeout bit %b with reason %b, actual %b with ",
         "reason %b"}, timed_out, REMOTE_ACCESS, seq.timed_out, seq.reason))
    if (seq.link_status == timed_out)
      `uvm_error("reg_timeout_link", $sformatf(
        "expected the link %s after a timeout, its status is %b",
        timed_out ? "down" : "up", seq.link_status))
  endtask

  // Answer arrives while the next access is already in progress
  local task answer_late();
    ucie_mailbox_seq next = new_mailbox(0, ucie_mailbox_seq::MailboxPollAlways);
    set_timeout(SHORT_CYCLES);
    time_out(SHORT_CYCLES, 0);
    fork
      start_on(0, next);
      begin
        #(PENDING_TIME);
        hold_answers(0);
      end
    join
  endtask

  // New value applies to an access that is already waiting
  local task rewrite(int unsigned cycles);
    ucie_mailbox_seq access = new_access(PATIENCE);
    set_timeout(2 * SHORT_CYCLES);
    hold_answers(1);
    fork
      start_on(0, access);
      begin
        #(PENDING_TIME);
        set_timeout(cycles);
        #(PATIENCE / 2);
        hold_answers(0);
      end
    join
    `uvm_info("mailbox_access", $sformatf(
      "with %0d cycles written into the wait it ended after %0.2f us, %s",
      cycles, access.took / 1us, access.ended_as.name()), UVM_LOW)
    if (cycles != 0) begin
      check_end(access, cycles * CYCLE);
      if (access.took > cycles * CYCLE + SLACK)
        `uvm_error("reg_timeout_old", "the wait went on with the old value")
    end else if (access.hangs || access.took < PATIENCE / 2 ||
                 access.ended_as != ucie_mailbox_seq::MailboxStatusSuccess)
      `uvm_error("reg_timeout_off",
        "expected no timeout once it was switched off")
    check_errors(0);
  endtask

  // Answer in time restarts the count. Then the number of timeouts set as
  // the threshold ends the link.
  local task reach_threshold();
    int unsigned     threshold;
    ucie_status_seq  seq = ucie_status_seq::type_id::create("seq");
    ucie_mailbox_seq last;
    start_on(0, seq);
    threshold = int'(seq.threshold);
    set_timeout(SHORT_CYCLES);
    repeat (2) begin
      repeat (threshold - 1) time_out(SHORT_CYCLES, 0);
      hold_answers(0);
      #(PENDING_TIME);
      start_on(0, new_mailbox(0, ucie_mailbox_seq::MailboxPollAlways));
    end
    p_sequencer.m_down_checker[0].link_error_ok = 1;
    repeat (threshold - 1) time_out(SHORT_CYCLES, 0);
    last = new_access(SHORT_CYCLES * CYCLE + SLACK);
    start_on(0, last);
    `uvm_info("mailbox_access", $sformatf(
      "timeout %0d in a row ended after %0.2f us with status %s", threshold,
      last.took / 1us, last.ended_as.name()), UVM_LOW)
    hold_answers(0);
    #(PENDING_TIME);
    check_errors(1);
    p_sequencer.m_down_checker[0].link_error_ok = 0;
  endtask
endclass
