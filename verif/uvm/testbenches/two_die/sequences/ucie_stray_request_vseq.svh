// Register requests of the old link reach a die while its link is down, and
// have to be dropped. An answer to one of them would be used as the answer to a
// new request with the same tag, so each new access is compared with the
// register itself.
class ucie_stray_request_vseq extends ucie_mailbox_vseq;
  localparam realtime LOOK_TIME = 10ns;

  // The late requests arrive this long after both dies went down
  localparam realtime LATE_STEP = 300ns;
  localparam int      ROUNDS    = 3;

  // Time for a packet to arrive
  localparam realtime PASS_TIME = 500ns;

  `uvm_object_utils(ucie_stray_request_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  protected virtual task use_every_way();
  endtask

  task body();
    super.body();
    foreach (p_sequencer.regs[i])
      for (int round_index = 0; round_index < ROUNDS && links_up(); round_index++)
        arrive_late(i, round_index * LATE_STEP);
    if (links_up()) send_traffic();
  endtask

  // One die's request is in flight when the link goes down, and arrives only
  // when both dies are down
  local task arrive_late(int die, realtime late);
    virtual link_if  link_vif = cfg.link_cfg[die].link_vif;
    ucie_mailbox_seq lost     = new_mailbox(die, ucie_mailbox_seq::MailboxPollSeldom);
    lost.accesses    = 1;
    lost.may_be_lost = 1;
    `uvm_info("stray_request", $sformatf(
      "a request of %s arrives %0.0f ns after the link went down",
      ucie_env_cfg::die_name(die), late / 1ns), UVM_LOW)
    use_both();
    link_vif.hold_packets('0, sb_packet::NO_REQUEST_BIT);
    link_vif.sb_let_pass = 1;
    fork
      start_on(die, lost);
      begin
        while (!link_vif.sb_stopped) #(LOOK_TIME);
        reset_link(die);
        #(late);
        link_vif.release_packets();
        #(PASS_TIME);
      end
    join
    `uvm_info("stray_request", $sformatf("the lost access ended with status %s, %s",
      lost.ended_as.name(), lost.hangs ? "it hangs" : "the mailbox is free"),
      UVM_LOW)
    if (lost.hangs)
      `uvm_error("mailbox_lost_link",
        "the access never ended with its link down")
    else if (lost.ended_as != ucie_mailbox_seq::MailboxStatusUnsupported)
      `uvm_error("stray_status", $sformatf(
        "expected an access of %s without an answer to end as refused, actual %s",
        ucie_env_cfg::die_name(die), lost.ended_as.name()))
    p_sequencer.m_reg_checker[die].forget_all(0);
    restart_link(die);
    if (links_up()) use_both();
  endtask

  local task use_both();
    fork
      start_on(0, new_mailbox(0, ucie_mailbox_seq::MailboxPollAlways));
      start_on(1, new_mailbox(1, ucie_mailbox_seq::MailboxPollAlways));
    join
  endtask
endclass
