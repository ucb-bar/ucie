// Software of one die and then of both uses the mailbox with traffic before and
// after it, with every method of waiting for an answer. Accesses that have to
// be refused follow, and then both dies use their own registers at the same
// time.
class ucie_mailbox_vseq extends ucie_link_vseq;
  localparam int ACCESSES = 20;

  // Access that is polled only once waits for its whole time limit
  localparam int ACCESSES_ONCE = 3;
  localparam int ACCESSES_BUSY = 100;

  // Polls of the mailbox within one time limit, on average twice this number
  localparam int LOOKS    = 40;

  typedef bit dies_t [NUM_DIES];

  `uvm_object_utils(ucie_mailbox_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task traffic_both_ways();
    super.traffic_both_ways();
    if (cfg.short_timeout != 0) shorten_timeouts();
    use_every_way();
    super.traffic_both_ways();
  endtask

  protected virtual task use_every_way();
    if (runs("polling")) poll_every_way();
    if (runs("refused")) foreach (p_sequencer.regs[i]) be_refused(i);
    if (runs("busy"))    keep_both_busy();
  endtask

  protected task shorten_timeouts();
    foreach (p_sequencer.regs[i]) begin
      ucie_timeout_seq seq = ucie_timeout_seq::type_id::create("seq");
      seq.cycles = cfg.short_timeout;
      start_on(i, seq);
    end
  endtask

  local task poll_every_way();
    ucie_mailbox_seq::mailbox_poll_e polling = polling.first();
    do begin
      if (cfg.polling inside {"", polling_plusarg(polling)}) begin
        use_mailboxes(polling, '{1, 0});
        use_mailboxes(polling, '{0, 1});
        use_mailboxes(polling, '{1, 1});
      end
      polling = polling.next();
    end while (polling != polling.first());
  endtask

  local task use_mailboxes(ucie_mailbox_seq::mailbox_poll_e polling, dies_t uses);
    string while_what = $sformatf("%s from die A %b and die B %b",
                                  polling.name(), uses[0], uses[1]);
    `uvm_info("mailbox_access", while_what, UVM_LOW)
    fork begin
      foreach (uses[i]) begin
        automatic int die = i;
        fork
          if (uses[die]) begin
            ucie_mailbox_seq mailbox = new_mailbox(die, polling);
            start_on(die, mailbox);
          end
        join_none
      end
      wait fork;
    end join
    report_waits({"software waited with ", while_what});
  endtask

  protected function ucie_mailbox_seq new_mailbox(
    int die, ucie_mailbox_seq::mailbox_poll_e polling
  );
    ucie_mailbox_seq mailbox = ucie_mailbox_seq::type_id::create("mailbox");
    mailbox.far_regs    = p_sequencer.regs[NUM_DIES - 1 - die];
    mailbox.accesses = polling == ucie_mailbox_seq::MailboxPollOnce ?
                          ACCESSES_ONCE : ACCESSES;
    mailbox.polling     = polling;
    mailbox.limit       = cfg.access_limit;
    mailbox.max_rest_ns = cfg.access_limit / LOOKS / 1ns;
    return mailbox;
  endfunction

  protected function void report_waits(string while_what);
    foreach (p_sequencer.m_reg_checker[i])
      p_sequencer.m_reg_checker[i].report_waits(while_what);
  endfunction

  local task be_refused(int die);
    ucie_refused_seq refused = ucie_refused_seq::type_id::create("refused");
    `uvm_info("mailbox_access", {ucie_env_cfg::die_name(die),
              " sends requests that have to be refused"}, UVM_LOW)
    refused.far_regs        = p_sequencer.regs[NUM_DIES - 1 - die];
    refused.link_vif        = cfg.link_cfg[die].link_vif;
    refused.answer_link_vif = cfg.link_cfg[NUM_DIES - 1 - die].link_vif;
    refused.chk             = p_sequencer.m_reg_checker[die];
    refused.limit           = cfg.access_limit;
    start_on(die, refused);
    report_waits("accesses were refused");
  endtask

  // Each die's own software and its remote compete for the port of the same
  // registers
  local task keep_both_busy();
    ucie_own_regs_seq own [NUM_DIES];
    `uvm_info("mailbox_access", "both dies use their own registers too", UVM_LOW)
    foreach (own[i]) begin
      own[i] = ucie_own_regs_seq::type_id::create(
      $sformatf("own[%0d]", i));
      own[i].limit = cfg.access_limit;
    end
    fork
      start_on(0, own[0]);
      start_on(1, own[1]);
      begin
        fork begin
          foreach (own[i]) begin
            automatic int die = i;
            fork
              begin
                ucie_mailbox_seq mailbox =
                  new_mailbox(die, ucie_mailbox_seq::MailboxPollAlways);
                mailbox.accesses = ACCESSES_BUSY;
                start_on(die, mailbox);
              end
            join_none
          end
          wait fork;
        end join
        foreach (own[i]) own[i].stop = 1;
      end
    join
    foreach (own[i])
      `uvm_info("mailbox_access", $sformatf(
        "%s used its own registers %0d times, the slowest took %0.0f ns",
        ucie_env_cfg::die_name(i), own[i].accesses, own[i].slowest / 1ns),
        UVM_LOW)
    report_waits("both dies used their own registers too");
  endtask

  local function string polling_plusarg(ucie_mailbox_seq::mailbox_poll_e polling);
    case (polling)
      ucie_mailbox_seq::MailboxPollAlways: return "always";
      ucie_mailbox_seq::MailboxPollSeldom: return "seldom";
      ucie_mailbox_seq::MailboxPollOnce: return "once";
      default: return "";
    endcase
  endfunction
endclass
