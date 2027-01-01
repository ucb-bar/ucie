// Far die's controller is reset during an access, at a later time in each
// round. The reset ends all requests of its software. Once the link is back,
// new accesses of both dies have to get their own answers and not an old one.
class ucie_mailbox_reset_vseq extends ucie_mailbox_vseq;
  // Times after the trigger, up to well past the answer
  localparam int      ROUNDS     = 6;
  localparam realtime RESET_STEP = 60ns;

  // Time in reset, far longer than a sideband packet
  localparam realtime RESET_TIME = 1us;
  localparam realtime LOOK_TIME  = 10ns;

  // Die A gives up a training after this many cycles of the 800 MHz clock, and
  // has left it after this time
  localparam int      GIVE_UP      = 16000;
  localparam realtime GIVE_UP_TIME = 60us;

  // Retrain that survived the reset would start in this time
  localparam realtime QUIET_TIME = 5us;

  // Adapter log of die B before the reset
  local ucie_lost_access_seq former;

  `uvm_object_utils(ucie_mailbox_reset_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  protected virtual task use_every_way();
  endtask

  task body();
    super.body();
    if (runs("access"))
      for (int i = 0; i < ROUNDS && links_up(); i++)
        reset_in_access(i % NUM_DIES, i * RESET_STEP);
    if (runs("retrain") && links_up()) reset_in_retrain();
    if (links_up()) send_traffic();
  endtask

  // With `both`, the far die also has an access in progress, whose answer
  // returns to a mailbox that no longer waits for it
  local task reset_in_access(bit both, realtime moment);
    ucie_mailbox_seq near    = lost_access(0);
    ucie_mailbox_seq far     = lost_access(1);
    int unsigned     earlier = cfg.phy_log_vif[0].completions;
    bit              answered;
    `uvm_info("mailbox_access", $sformatf(
      "die B loses its controller %0.0f ns into an access of %s",
      moment / 1ns, both ? "both dies" : "die A"), UVM_LOW)
    former = look();
    former.after_reset = 0;
    start_on(1, former);
    fork
      start_on(0, near);
      if (both) start_on(1, far);
    join_none
    wait (near.started > 0 && (!both || far.started > 0));
    #(moment);
    lose_controller();

    // Answer arrives completely before the end of the link, or never
    answered = cfg.phy_log_vif[0].completions != earlier;
    if (both) far.wait_for_sequence_state(UVM_FINISHED);
    if (both && far.hangs)
      `uvm_error("mailbox_lost_other", "die B's own access never ended")
    train_again();
    if (!links_up()) return;
    p_sequencer.m_reg_checker[0].forget_unanswered();
    start_on(1, new_mailbox(1, ucie_mailbox_seq::MailboxPollAlways));
    near.wait_for_sequence_state(UVM_FINISHED);
    `uvm_info("mailbox_access", $sformatf(
      "die A's lost access %s after %0.1f us with status %s",
      near.hangs ? "still holds the mailbox" : "ended", near.took / 1us,
      near.ended_as.name()), UVM_LOW)
    if (near.hangs)
      `uvm_error("mailbox_lost_stuck", "die A's mailbox never got free again")
    else if (near.ended_as != (answered ? ucie_mailbox_seq::MailboxStatusSuccess :
                                          ucie_mailbox_seq::MailboxStatusUnsupported))
      `uvm_error("mailbox_lost_answer", $sformatf(
        "expected die A's access to end %s, actual %s",
        answered ? "with the received answer" : "as refused without one",
        near.ended_as.name()))
    if (!near.hangs) start_on(0, new_mailbox(0, ucie_mailbox_seq::MailboxPollAlways));
    report_waits("die B's controller had been reset");
  endtask

  // Resets die B's controller. Its access ends as refused, and so does one made
  // during the reset. Neither has a header to log.
  local task lose_controller();
    ucie_lost_access_seq later  = look();
    ucie_mailbox_seq     access = lost_access(1);
    bit                  busy   = p_sequencer.m_reg_checker[1].is_busy();

    // Reset can cut a packet of die B in two
    cfg.link_cfg[1].start_cut();
    start_on(1, ucie_hold_reset_seq::type_id::create("hold"));
    cfg.link_cfg[1].end_cut();
    p_sequencer.m_reg_checker[1].forget_all();
    later.asks = 1;
    start_on(1, later);
    if (busy) check_refused("under way", later.status);
    start_on(1, access);
    p_sequencer.m_reg_checker[1].note_kept_back();
    if (access.hangs)
      `uvm_error("mailbox_lost_in_reset", "an access made in reset never ended")
    else check_refused("made in reset", access.ended_as);
    later = look();
    start_on(1, later);
    if (later.header_low != former.header_low ||
        later.header_high != former.header_high)
      `uvm_error("mailbox_log_changes", $sformatf(
        "expected Header Log 1 to stay 0x%0h 0x%0h without a completion, actual 0x%0h 0x%0h",
        former.header_high, former.header_low, later.header_high,
        later.header_low))
    #(RESET_TIME);
  endtask

  local function ucie_lost_access_seq look();
    return ucie_lost_access_seq::type_id::create("look");
  endfunction

  local function void check_refused(string which, uvm_reg_data_t status);
    if (status != ucie_mailbox_seq::MailboxStatusUnsupported)
      `uvm_error("mailbox_lost_status", $sformatf(
        "expected an access %s to end as refused, its status is %b", which,
        2'(status)))
  endfunction

  // Software of die B requests a retrain, and its controller is reset halfway,
  // between two tests. Die A gets no response and ends in LinkError. The next
  // link must not start with that retrain.
  local task reset_in_retrain();
    ucie_retrain_seq redo     [NUM_DIES];
    int unsigned     retrains [NUM_DIES];
    foreach (redo[i]) redo[i] = ucie_retrain_seq::type_id::create(
      $sformatf("redo[%0d]", i));
    `uvm_info("mailbox_access", "die B loses its controller in a retrain", UVM_LOW)
    set_training_time(0, GIVE_UP);
    former = look();
    former.after_reset = 0;
    start_on(1, former);
    p_sequencer.m_down_checker[0].link_error_ok = 1;
    fork
      serve_retrain(0, redo[0], 0);
      serve_retrain(1, redo[1], 1);
      begin
        while (cfg.log[1].state() != LtsmStateValTrainVref) #(LOOK_TIME);
        lose_controller();
        foreach (cfg.log[i]) cfg.log[i].taken_down = 1;
      end
    join
    wait_for_end(0);
    p_sequencer.m_down_checker[0].link_error_ok = 0;
    restore_training_time(0);
    foreach (retrains[i]) retrains[i] = cfg.log[i].visits(LtsmStatePhyRetrain);
    train_links(1);
    check_rate();
    #(QUIET_TIME);
    foreach (retrains[i])
      if (cfg.log[i].visits(LtsmStatePhyRetrain) != retrains[i])
        `uvm_error("stale_request_retrain", {"expected no retrain of ",
          ucie_env_cfg::die_name(i), " on the new link"})
  endtask

  // Without a remote, die A leaves its training only by its own timeouts
  local task wait_for_end(int die);
    ucie_link_down_seq seq = ucie_link_down_seq::type_id::create("seq");
    seq.field = "link_training";
    seq.limit = GIVE_UP_TIME;
    start_on(die, seq);
  endtask

  local function ucie_mailbox_seq lost_access(int die);
    ucie_mailbox_seq access = new_mailbox(die, ucie_mailbox_seq::MailboxPollSeldom);
    access.accesses    = 1;
    access.may_be_lost = 1;

    // PHY's log identifies a complete answer by its 64 bits
    access.only_wide   = 1;
    return access;
  endfunction

  // Die that is still up answers a start with LinkError, which would end the
  // training of a remote that starts at the same time. Die B therefore stays in
  // reset until die A has left LinkError and waits for its remote.
  local task train_again();
    ucie_trainer_seq trainers [NUM_DIES];
    realtime         start = $realtime;
    bit              fell;
    foreach (trainers[i]) begin
      trainers[i] = ucie_trainer_seq::type_id::create(
      $sformatf("trainers[%0d]", i));
      trainers[i].target_rate = cfg.rate;
    end
    p_sequencer.m_down_checker[0].link_error_ok = 1;
    fork
      start_on(0, trainers[0]);
      begin
        while (!(fell && p_sequencer.m_fdi_monitor[0].status == FdiStateReset) &&
               $realtime - start < cfg.train_limit) begin
          #(LOOK_TIME);
          fell |= p_sequencer.m_fdi_monitor[0].status == FdiStateLinkError;
        end
        start_on(1, trainers[1]);
      end
    join
    p_sequencer.m_down_checker[0].link_error_ok = 0;
    check_rate();
  endtask
endclass
