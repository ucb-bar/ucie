// Adapters have agreed on LinkReset while die B's answer to die A's request
// for Active is late, and die A's software then requests Disabled. Its Adapter
// has one request pending and may not send another before that answer has
// arrived. Afterwards it has to send the new request, and both dies end in
// Disabled. Die B's link is down by then, so no answer from it is required. Die
// A's RDI stays in Active during this time, as die B's Physical Layer delays
// LinkReset.
//
// In the part "never" that answer is lost and RDI isn't delayed. The link goes
// down without the answer, so die A's Adapter never sends its request. With RDI
// down it doesn't have to notify die B, which may stay in LinkReset.
//
// In the part "goes_on" die A's Protocol Layer requests Active again, and then
// RDI goes down with the answer still missing. It has requested Disabled first,
// so FDI passes through that state and doesn't go directly to Reset.
class ucie_disable_behind_vseq extends ucie_old_request_vseq;
  localparam logic [15:0] SAY_ACTIVE  = 16'h0401;
  localparam string       ASK_DISABLE = "LinkMgmt.Adapter0.Req.Disable";

  // Far longer than an unblocked request needs to reach the wires
  localparam realtime QUIET_TIME = 2us;
  localparam realtime ASK_LIMIT  = 2us;

  // Many clocks, but much less than any limit
  localparam realtime     HOLD_TIME   = 500ns;

  `uvm_object_utils(ucie_disable_behind_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    current_case = '{"answer_linkreset", SAY_ACTIVE, LinkDownReset, 0};
    if (cfg.wants_only("never")) cfg.adapter_timeout[0] = WAIT_CYCLES;
    fork
      start_memories();
    join_none
    bring_up();
    cfg.adapter_timeout[0] = -1;
  endtask

  protected virtual task go_down(virtual link_if link_vif);
    realtime start = $realtime;
    realtime asked;
    if (cfg.wants_only("never")) begin
      go_down_alone(link_vif);
      return;
    end
    request(1, LinkDownReset);
    while (!is_between(FdiStateLinkReset) && $realtime - start < DOWN_LIMIT)
      #(LOOK_TIME);
    asked = $realtime;
    if (runs("goes_on") && !runs("late")) begin
      go_on_to_active(link_vif, asked);
      return;
    end
    request(0, LinkDownDisabled);
    #(QUIET_TIME);

    // Situation under test. Without it the run has no result.
    if (link_vif.sb_dropped != 1 || !link_vif.sb_stopped ||
        rdi_state(0) != FdiStateActive)
      `uvm_error("disable_behind_case", $sformatf(
        {"expected one answer to be late and RDI in ACTIVE, %0d are late, ",
         "RDI is in %s, held %b"}, link_vif.sb_dropped, rdi_state(0).name(),
        link_vif.sb_stopped))
    if (cfg.log[0].sent_since(ASK_DISABLE, asked))
      `uvm_error("disable_behind_early", $sformatf(
        "expected no %s before the answer for Active, it was sent at %0.3f us",
        ASK_DISABLE, cfg.log[0].sent_at[ASK_DISABLE] / 1us))
    give_late_answer(link_vif);
    start = $realtime;
    while (!cfg.log[0].sent_since(ASK_DISABLE, asked) &&
           $realtime - start < ASK_LIMIT) #(LOOK_TIME);
    if (!cfg.log[0].sent_since(ASK_DISABLE, asked))
      `uvm_error("disable_sent_after_late_answer", $sformatf(
        "expected %s within %0.1f us after the late answer", ASK_DISABLE,
        ASK_LIMIT / 1us))
    `uvm_info("disable_behind", $sformatf(
      "%s was sent %0.3f us after the late answer", ASK_DISABLE,
      (cfg.log[0].sent_at[ASK_DISABLE] - start) / 1us), UVM_LOW)
    link_vif.release_packets();
    #(DOWN_REST);
    check_states(0, FdiStateDisabled);
    check_states(1, FdiStateDisabled);
    request(0, LinkDownStays);
  endtask

  local task go_on_to_active(virtual link_if link_vif, realtime asked);
    fdi_monitor fdi = p_sequencer.m_fdi_monitor[0];
    ask(FdiStateDisabled, '{FdiStateDisabled});
    if (fdi.status != FdiStateLinkReset || link_vif.sb_dropped != 1 ||
        !link_vif.sb_stopped || rdi_state(0) != FdiStateActive)
      `uvm_error("disable_behind_case", $sformatf(
        "expected FDI in LinkReset and RDI in ACTIVE, they are in %s and %s",
        fdi.status.name(), rdi_state(0).name()))
    ask(FdiStateActive, '{FdiStateActive});

    // RDI goes down while the answer is still missing
    link_vif.relay_packets();
    #(ASK_LIMIT);
    `uvm_info("disable_behind", $sformatf(
      "requests Active, FDI in Disabled %s, in Reset %s, now in %s",
      when_in(fdi, FdiStateDisabled, asked), when_in(fdi, FdiStateReset, asked),
      fdi.status.name()), UVM_LOW)
    if (!was_in(fdi, FdiStateDisabled, asked) ||
        was_in(fdi, FdiStateReset, asked) &&
        fdi.seen_at[FdiStateReset] < fdi.seen_at[FdiStateDisabled])
      `uvm_error("disable_behind_passed", $sformatf(
        "expected FDI to go through Disabled before Reset, it was there %s",
        when_in(fdi, FdiStateDisabled, asked)))
    ask(FdiStateReset, '{});
  endtask

  local static function bit was_in(fdi_monitor fdi, fdi_state_e state,
                                   realtime since);
    return fdi.seen_at.exists(state) && fdi.seen_at[state] > since;
  endfunction

  local static function string when_in(fdi_monitor fdi, fdi_state_e state,
                                       realtime since);
    if (!was_in(fdi, state, since)) return "never";
    return $sformatf("after %0.3f us", (fdi.seen_at[state] - since) / 1us);
  endfunction

  local task ask(fdi_state_e wanted, fdi_state_e answers [$]);
    fdi_ask_seq seq = fdi_ask_seq::type_id::create("seq");
    seq.wanted  = wanted;
    seq.answers = answers;
    seq.limit   = HOLD_TIME;
    seq.start(p_sequencer.fdi_sequencer[0]);
  endtask

  // Checks the end after the old wait would have ended in any case
  local task go_down_alone(virtual link_if link_vif);
    ucie_status_seq status = ucie_status_seq::type_id::create("status");
    realtime        start  = $realtime;
    realtime        sent   = cfg.log[0].sent_at[REQUEST];

    // Only the answer for Active is still removed
    link_vif.relay_packets();
    request(1, LinkDownReset);
    while (p_sequencer.m_fdi_monitor[0].status != FdiStateLinkReset &&
           $realtime - start < DOWN_LIMIT) #(LOOK_TIME);
    request(0, LinkDownDisabled);
    #(sent + 2 * LONGEST - $realtime);
    `uvm_info("disable_behind", $sformatf(
      "without the answer, %0d lost, FDI in %s and %s, %s %s", link_vif.sb_dropped,
      p_sequencer.m_fdi_monitor[0].status.name(),
      p_sequencer.m_fdi_monitor[1].status.name(), ASK_DISABLE,
      cfg.log[0].sent_since(ASK_DISABLE, start) ? "sent" : "not sent"),
      UVM_LOW)
    if (link_vif.sb_dropped != 1)
      `uvm_error("disable_behind_case", $sformatf(
        "expected one lost answer for Active, actual %0d", link_vif.sb_dropped))
    check_states(0, FdiStateDisabled);
    if (p_sequencer.m_fdi_monitor[1].status == FdiStateLinkReset)
      check_states(1, FdiStateLinkReset);
    else check_states(1, FdiStateDisabled);
    if (cfg.log[0].sent_since(ASK_DISABLE, start))
      `uvm_error("disable_behind_sent", $sformatf(
        "expected no %s while the answer for Active is missing", ASK_DISABLE))
    start_on(0, status);
    if (status.timed_out)
      `uvm_error("disable_behind_timeout", $sformatf(
        "expected no Adapter Timeout on the way to Disabled, got reason %b",
        4'(status.reason)))
    request(0, LinkDownStays);
  endtask

  // Sent after any packet that is already on the wires
  local task give_late_answer(virtual link_if link_vif);
    sb_packet packet = sb_packet::type_id::create("packet");
    packet.header = sb_packet::vendor_message(SAY_ACTIVE, '0, TO_ADAPTER);
    packet.fix_parity();
    link_vif.sb_drop = 0;
    link_vif.sb_extra.push_back(packet.raw());
    while (link_vif.sb_extra.size() > 0) #(CYCLE);
    #(SB_PACKET_BITS * CYCLE);
  endtask
endclass
