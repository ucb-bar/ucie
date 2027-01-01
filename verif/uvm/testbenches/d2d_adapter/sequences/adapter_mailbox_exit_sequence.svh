// Remote doesn't answer a mailbox access, and then the link goes down, with
// each kind of exit
class adapter_mailbox_exit_sequence extends adapter_base_sequence;
  localparam int unsigned ROUNDS = 8;
  localparam int unsigned HEAD_START_MOST = 400;
  localparam int unsigned NEVER_ANSWERS = 100;

  // Counted from the end of the link, and longer than the timeout of an access
  localparam realtime PATIENCE = 20us;
  int unsigned timeout_cycles;

  // Written by a thread that may run on after the round that started it
  local bit is_over = 1;

  `uvm_object_utils(adapter_mailbox_exit_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    int unsigned rounds;
    while (rounds < ROUNDS && is_over) begin
      settle();
      lose_link();
      rounds++;
    end
    `uvm_info("rounds", $sformatf("%0d of %0d ran", rounds, ROUNDS), UVM_LOW)
    settle();
  endtask

  // Mailbox accepts no other access before this one has ended
  local task lose_link();
    realtime patience = PATIENCE + timeout_cycles * 1ns;
    int unsigned usual_silence = p_sequencer.remote_sequencer.cfg.silent_percent;
    p_sequencer.remote_sequencer.cfg.silent_percent = NEVER_ANSWERS;
    is_over = 0;
    fork
      begin
        use_mailbox();
        is_over = 1;
      end
    join_none
    #($urandom_range(HEAD_START_MOST) * 1ns);
    leave();
    fork begin
      fork
        wait (is_over);
        #patience;
      join_any
      disable fork;
    end join
    if (!is_over)
      `uvm_error("access_kept_open", $sformatf(
          "expected the access over within %0t of the lost link, %s",
          patience, "actual still open"))
    p_sequencer.remote_sequencer.cfg.silent_percent = usual_silence;
  endtask

  protected virtual task use_mailbox();
    mailbox_access access = mailbox_access::type_id::create("access");
    start_item(access, -1, p_sequencer.mailbox_sequencer);
    if (!access.randomize() with {flaw == MailboxFlawNone;})
      `uvm_fatal("randomize", "mailbox access")
    finish_item(access);
  endtask

  // Mostly Disabled, requested by either die
  local task leave();
    state_status_e reached;
    randcase
      2: request_state(RequestDisabled, reached);
      2: if (layer_types_pkg::is_active(p_sequencer.rdi_sequencer.link.status))
           ask_remote(SidebandMsgLinkMgmtAdapter0ReqDisable);
      1: request_state(RequestLinkReset, reached);
      1: take_link_down();
    endcase
  endtask
endclass
