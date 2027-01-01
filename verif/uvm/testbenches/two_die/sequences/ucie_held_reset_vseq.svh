// One die's software resets the registers of its link and releases them only
// after some time. The remote isn't notified of the reset, so its reads have to
// be answered in the time that the spec gives for every request.
class ucie_held_reset_vseq extends ucie_mailbox_vseq;
  localparam string LINK_RESET_WORD = "ucieLinkReset";
  localparam int    READS           = 10;

  // Remote's own timeout. An injected fault needs a shorter one, as the run
  // would otherwise take hours.
  local realtime answer_time = 8ms;

  `uvm_object_utils(ucie_held_reset_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    int us;
    int first = $urandom_range(NUM_DIES - 1);
    if ($value$plusargs("ANSWER_US=%d", us)) answer_time = us * 1us;
    fork
      start_memories();
    join_none
    bring_up_and_check();
    if (!links_up()) return;
    for (int i = 0; i < NUM_DIES && links_up(); i++)
      read_while_held(first ^ i);
  endtask

  // Reads are compared with the values that the die's own software reads
  // meanwhile
  local task read_while_held(int die);
    int              remote_die = NUM_DIES - 1 - die;
    ucie_mailbox_seq read       = new_mailbox(remote_die, ucie_mailbox_seq::MailboxPollAlways);
    read.accesses   = READS;
    read.only_reads = 1;
    read.limit      = answer_time;
    hold(die, 1);
    start_on(remote_die, read);
    hold(die, 0);
    if (read.hangs)
      `uvm_error("held_reset", $sformatf(
        "expected an answer of %s within %0.3f ms while its link is reset",
        ucie_env_cfg::die_name(die), answer_time / 1ms))
    report_waits({ucie_env_cfg::die_name(die), " held its link reset"});
  endtask

  local task hold(int die, bit held);
    ucie_word_seq seq = ucie_word_seq::type_id::create("seq");
    seq.word  = LINK_RESET_WORD;
    seq.value = held;
    start_on(die, seq);
  endtask
endclass
