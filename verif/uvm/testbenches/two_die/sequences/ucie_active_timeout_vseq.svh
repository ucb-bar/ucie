// Die B's request for ACTIVE reaches die A late, or never. Die A counts from
// the first bit of its own request, regardless of the answer, and each Stall
// form of the missing request restarts the full time.
class ucie_active_timeout_vseq extends ucie_link_vseq;
  localparam int unsigned TIMEOUT_CYCLES = 4000;
  localparam realtime     TIMEOUT        = TIMEOUT_CYCLES * CYCLE;

  // Time between two Stall messages, slightly less than the timeout
  localparam realtime     STALL_TIME     = 0.9 * TIMEOUT;

  // Delay of the answer to die A's request, large enough to show that the time
  // counts from the request
  localparam realtime     ANSWER_DELAY   = 0.4 * TIMEOUT;

  // Time from the end of the wait until FDI shows it
  localparam realtime SLACK     = 500ns;
  localparam realtime LOOK_TIME = 10ns;
  localparam int      STALLS    = 2;

  localparam string       REQUEST      = "LinkMgmt.Adapter0.Req.Active";
  localparam logic [15:0] REQUEST_CODE = 16'h0301;

  // Code in Header Log 2 for a missing request of the remote
  localparam logic [3:0] NO_REQUEST = 4'b0011;

  local bit came_late;

  `uvm_object_utils(ucie_active_timeout_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  protected virtual task train_links(bit again);
    virtual link_if link_vif = cfg.link_cfg[1].link_vif;
    link_vif.hold_packets(
      sb_packet::match_message(sb_packet::OP_MSG, REQUEST_CODE),
      sb_packet::message_bits());
    fork
      super.train_links(again);
      begin
        while (!link_vif.sb_stopped || !cfg.log[0].sent_at.exists(REQUEST))
          #(LOOK_TIME);
        if (cfg.wants_only("never"))        run_out(link_vif, 0);
        else if (cfg.wants_only("stalled")) run_out(link_vif, STALLS);
        else if (cfg.wants_only("late"))    come_late(link_vif, 0);
        else                                come_late(link_vif, STALLS);
        link_vif.release_packets();
      end
    join
    if (came_late) check_no_timeout();
  endtask

  // Request arrives after this many Stalls, each within the timeout. Until
  // then die A must neither give up nor act as if the request had arrived.
  local task come_late(virtual link_if link_vif, int stalls);
    virtual fdi_if fdi_vif = p_sequencer.m_fdi_monitor[0].fdi_vif;
    realtime       since   = cfg.log[0].sent_at[REQUEST];
    int unsigned   moves   = fdi_vif.moves;
    link_vif.sb_let_pass = 1;
    send_stalls(link_vif, stalls, since);
    wait_until(since + STALL_TIME);
    if (fdi_vif.moves != moves)
      `uvm_error("active_timeout_early", $sformatf(
        "expected die A to wait for the remote's request, FDI went to %s",
        p_sequencer.m_fdi_monitor[0].status.name()))
    came_late = 1;
  endtask

  // Request never arrives. Without a Stall, only the time since die A's own
  // request counts, and the late answer to it has no effect.
  local task run_out(virtual link_if link_vif, int stalls);
    realtime since = cfg.log[0].sent_at[REQUEST];
    realtime elapsed;
    p_sequencer.m_down_checker[0].link_error_ok = 1;
    if (stalls == 0) #(ANSWER_DELAY);
    link_vif.sb_let_pass = 1;
    send_stalls(link_vif, stalls, since);
    while (p_sequencer.m_fdi_monitor[0].status != FdiStateLinkError &&
           $realtime - since < 2 * TIMEOUT) #(LOOK_TIME);
    elapsed = $realtime - since;
    `uvm_info("active_timeout", $sformatf(
      "die A gave up %0.2f us after %s", elapsed / 1us,
      stalls > 0 ? "the last Stall" : "its own request"), UVM_LOW)
    if (elapsed < TIMEOUT || elapsed > TIMEOUT + SLACK)
      `uvm_error("active_timeout_time", $sformatf(
        "expected die A to give up after %0.2f us, it took %0.2f us",
        TIMEOUT / 1us, elapsed / 1us))
    check_reason();

    // From here on a link that doesn't come up isn't an error. The next link
    // has the usual time and no reason for a LinkError.
    foreach (cfg.log[i]) cfg.log[i].taken_down = 1;
    p_sequencer.m_down_checker[0].link_error_ok = 0;
    cfg.adapter_timeout[0]                      = -1;
  endtask

  // Time restarts when the last bit of a Stall has arrived
  local task send_stalls(
    virtual link_if link_vif, int stalls, ref realtime since
  );
    repeat (stalls) begin
      wait_until(since + STALL_TIME);
      link_vif.sb_extra.push_back(
        sb_packet::stall_of(link_vif.sb_stopped_header, REQUEST_CODE));
      while (link_vif.sb_extra.size() > 0) #(LOOK_TIME);
      since = $realtime + SB_PACKET_BITS * CYCLE;
      `uvm_info("stall_message", {"sent a Stall for ", REQUEST}, UVM_LOW)
    end
  endtask

  local task wait_until(realtime moment);
    if ($realtime < moment) #(moment - $realtime);
  endtask

  // Request that arrives in time ends the count, and software reads a link
  // and no timeout
  local task check_no_timeout();
    ucie_status_seq seq = ucie_status_seq::type_id::create("seq");
    start_on(0, seq);
    if (seq.timed_out || !seq.link_status)
      `uvm_error("active_timeout_none", $sformatf(
        {"expected no Adapter Timeout and a link, got bit %b, reason %b and ",
         "link status %b"}, seq.timed_out, seq.reason, seq.link_status))
  endtask

  local task check_reason();
    ucie_status_seq seq = ucie_status_seq::type_id::create("seq");
    start_on(0, seq);
    if (!seq.timed_out || seq.reason != NO_REQUEST || seq.link_status)
      `uvm_error("active_timeout_bit", $sformatf(
        {"expected the Adapter Timeout bit with reason %b and no link, got ",
         "bit %b, reason %b and link status %b"}, NO_REQUEST, seq.timed_out,
        seq.reason, seq.link_status))
  endtask
endclass
