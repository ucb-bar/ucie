// Die B's Adapter is broken. It never answers die A's request for Active and
// continuously sends Stalls for requests that die A never sent. These don't
// belong to the pending request, so die A has to time out. In the part
// "stalled" one Stall belongs to the request and restarts the full time, and
// the others continue after it.
class ucie_dead_adapter_vseq extends ucie_link_vseq;
  // Cycles of the 800 MHz clock that replace the 8 ms of the spec
  localparam int unsigned WAIT_CYCLES = 16000;
  localparam realtime     SHORTEST    = WAIT_CYCLES * CYCLE;
  localparam realtime     LONGEST     = 1.5 * SHORTEST;
  localparam realtime     GIVE_UP     = 2.5 * SHORTEST;
  localparam realtime     STALL_EVERY = 0.2 * SHORTEST;
  localparam realtime     LOOK_TIME   = 10ns;

  localparam string       REQUEST = "LinkMgmt.Adapter0.Req.Active";
  localparam logic [15:0] ANSWER  = 16'h0401;

  // Answers for L1, L2, LinkReset and Disabled and the refusals of the
  // first two. The order before the end doesn't matter.
  localparam logic [15:0] OTHERS []   = '{
    16'h0409, 16'h040C, 16'h0404, 16'h0408, 16'h0402};

  // Code in Header Log 2 for a request without an answer
  localparam logic [3:0]  NO_ANSWER   = 4'b0010;

  `uvm_object_utils(ucie_dead_adapter_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  protected virtual task train_links(bit again);
    virtual link_if link_vif = cfg.link_cfg[1].link_vif;
    realtime        start    = $realtime;
    link_vif.hold_packets(
      sb_packet::match_message(sb_packet::OP_MSG, ANSWER),
      sb_packet::message_bits());
    link_vif.sb_let_pass                        = 1;
    p_sequencer.m_down_checker[1].bench_stalls  = 1;
    p_sequencer.m_pm_checker[1].bench_stalls    = 1;
    p_sequencer.m_down_checker[0].link_error_ok = 1;
    fork
      super.train_links(again);
      begin
        while (!link_vif.sb_stopped || !cfg.log[0].sent_since(REQUEST, start))
          #(LOOK_TIME);
        run_out(link_vif);
        foreach (cfg.log[i]) cfg.log[i].taken_down = 1;
      end
    join
    link_vif.release_packets();
    p_sequencer.m_down_checker[1].bench_stalls = 0;
    p_sequencer.m_pm_checker[1].bench_stalls   = 0;

    // Next link has the usual time and no reason for a LinkError
    p_sequencer.m_down_checker[0].link_error_ok = 0;
    cfg.adapter_timeout[0]                      = -1;
  endtask

  // Adapter's time starts when it has passed on the request, which is the
  // last event that it can observe. The first bit on the wire is never before
  // that, so the time from there on is at least as long as the Adapter's own.
  // The last bit would add the time in which die A's own PHY sends the packet.
  // A Stall of the request restarts the time, and die A can't have received it
  // before its last bit.
  local task run_out(virtual link_if link_vif);
    ucie_status_seq status          = ucie_status_seq::type_id::create("status");
    realtime        since           = cfg.log[0].sent_at[REQUEST];
    realtime        last_request_at = since;
    realtime        elapsed;
    int unsigned    stalls;
    bit             is_stalled_case = cfg.wants_only("stalled");
    while (p_sequencer.m_fdi_monitor[0].status != FdiStateLinkError &&
           $realtime - since < GIVE_UP) begin
      #(LOOK_TIME);
      if ($realtime - last_request_at < STALL_EVERY) continue;
      if (is_stalled_case && stalls == 2) begin
        send_stall(link_vif, ANSWER);
        since           = $realtime;
        is_stalled_case = 0;
      end else send_stall(link_vif, OTHERS[stalls % OTHERS.size()]);
      stalls++;
      last_request_at = $realtime;
    end
    elapsed = $realtime - since;
    `uvm_info("dead_adapter", $sformatf(
      "die A gave up %0.2f us after %s, with %0d Stalls", elapsed / 1us,
      cfg.wants_only("stalled") ? "the Stall of its request" : "its request",
      stalls), UVM_LOW)
    if (stalls < OTHERS.size() - 1 || is_stalled_case)
      `uvm_error("dead_adapter_case", $sformatf(
        "expected a Stall in every part of the wait, actual %0d", stalls))
    if (elapsed < SHORTEST || elapsed > LONGEST)
      `uvm_error("dead_adapter_time", $sformatf(
        "expected die A to give up after %0.2f to %0.2f us, it took %0.2f us",
        SHORTEST / 1us, LONGEST / 1us, elapsed / 1us))
    start_on(0, status);
    if (!status.timed_out || status.reason != NO_ANSWER || status.link_status)
      `uvm_error("dead_adapter_bit", $sformatf(
        {"expected the Adapter Timeout bit with reason %b and no link, got ",
         "bit %b, reason %b and link status %b"}, NO_ANSWER, status.timed_out,
        4'(status.reason), status.link_status))
  endtask

  // Returns with the last bit on the wire
  local task send_stall(virtual link_if link_vif, logic [15:0] code);
    link_vif.sb_extra.push_back(
      sb_packet::stall_of(link_vif.sb_stopped_header, code));
    while (link_vif.sb_extra.size() > 0) #(CYCLE);
    #(SB_PACKET_BITS * CYCLE);
  endtask
endclass
