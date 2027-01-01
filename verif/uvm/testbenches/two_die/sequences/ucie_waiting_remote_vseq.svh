// Retrain occurs while die A brings its Protocol Layer up, and the remote
// requests Active only once. The remote may do no more, as it waits for the
// answer to its pending request. Both dies still have to get to Active.
//
// In the part "owed" the request came before the Retrain and die A could not
// answer it yet, as die B's capabilities were still in flight. In the part
// "given" die A had sent its answer before the Retrain, and die A's own request
// was still in flight.
//
// Die B is a die of the design and may repeat its request. The testbench
// removes that request from the wires and answers it in place of die A once die
// A has sent its answer.
class ucie_waiting_remote_vseq extends ucie_link_vseq;
  localparam logic [15:0] CAPABILITIES = 16'h0100;
  localparam logic [15:0] ASK_ACTIVE   = 16'h0301;
  localparam logic [15:0] SAY_ACTIVE   = 16'h0401;
  localparam logic [7:0]  ACTIVE_KIND  = 8'h01;
  localparam logic [2:0]  TO_ADAPTER   = 3'b101;
  localparam string       REQUEST      = "LinkMgmt.Adapter0.Req.Active";
  localparam string       ANSWER       = "LinkMgmt.Adapter0.Rsp.Active";
  localparam realtime     LOOK_TIME    = 10ns;

  // For a packet to arrive and a die to react to it
  localparam realtime     REST         = 1us;

  // Enough clocks at any rate, and much shorter than a Retrain
  localparam realtime     NOTHING_TIME = 100ns;

  // Far more than the time for the few remaining packets, and far less than the
  // 8 ms after which a die may give up
  localparam realtime     UP_LIMIT     = 20us;

  local bit    given;
  local string case_name;

  `uvm_object_utils(ucie_waiting_remote_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  protected virtual task train_links(bit again);
    given     = !runs("owed") && runs("given");
    case_name = given ? "given" : "owed";
    if (given) hold(0, sb_packet::OP_MSG, ASK_ACTIVE);
    else       hold(1, sb_packet::OP_MSG_DATA, CAPABILITIES);
    fork
      super.train_links(again);
      retrain_and_look();
    join
    foreach (cfg.link_cfg[i]) cfg.link_cfg[i].link_vif.release_packets();
  endtask

  // All other packets may pass
  local function void hold(int die, logic [4:0] opcode, logic [15:0] code);
    virtual link_if link_vif = cfg.link_cfg[die].link_vif;
    link_vif.hold_packets(sb_packet::match_message(opcode, code),
                       sb_packet::message_bits());
    link_vif.sb_let_pass = 1;
  endfunction

  local task retrain_and_look();
    realtime     start = $realtime;
    realtime     retrained;
    int unsigned stays = cfg.phy_log_vif[0].active_stays;
    bit          ready;
    while (!(given ? cfg.log[0].sent_since(ANSWER, start)
                   : cfg.log[1].sent_since(REQUEST, start)) &&
           $realtime - start < cfg.train_limit) #(LOOK_TIME);
    #(REST);
    ready = cfg.log[1].sent_since(REQUEST, start) &&
            cfg.log[0].sent_since(ANSWER, start) == given &&
            cfg.link_cfg[given ? 0 : 1].link_vif.sb_stopped &&
            !fdi_is_up(0) && !fdi_is_up(1);
    cfg.phy_log_vif[1].ask_for(FdiStateRetrain);
    while ((rdi_state(0) == FdiStateActive || rdi_state(1) == FdiStateActive) &&
           $realtime - start < cfg.train_limit) #(LOOK_TIME);
    take_requests();

    // Adapter removes its request before it requests Active again. Its own
    // request changed in this way while the forced one hid it from the PHY.
    cfg.phy_log_vif[1].ask_for(FdiStateReset);
    #(NOTHING_TIME);
    cfg.phy_log_vif[1].ask_no_more();
    while ((rdi_state(0) != FdiStateActive || rdi_state(1) != FdiStateActive) &&
           $realtime - start < cfg.train_limit) #(LOOK_TIME);
    stays = cfg.phy_log_vif[0].active_stays - stays;
    if (!ready || stays != 2)
      `uvm_error("waiting_remote_case", $sformatf(
        {"expected one Retrain with a request open and its answer %s, ready ",
         "%b, RDI was in ACTIVE %0d times"}, case_name, ready, stays))
    retrained = $realtime;
    #(REST);

    // Held packets pass from here on, but not a repeated request of die B
    foreach (cfg.link_cfg[i]) cfg.link_cfg[i].link_vif.relay_packets();
    see_both_up(start, retrained);
  endtask

  // Drops die B's requests from here on. Its capabilities remain held
  local function void take_requests();
    virtual link_if link_vif = cfg.link_cfg[1].link_vif;
    link_vif.drop_packets(
      sb_packet::match_message(sb_packet::OP_MSG, ASK_ACTIVE),
      sb_packet::message_bits());
    if (!given) hold(1, sb_packet::OP_MSG_DATA, CAPABILITIES);
  endfunction

  local task see_both_up(realtime start, realtime retrained);
    ucie_status_seq status;
    int unsigned    answered;
    bit             too_soon;
    while (!(fdi_is_up(0) && fdi_is_up(1)) &&
           $realtime - retrained < UP_LIMIT) begin
      #(LOOK_TIME);
      if (cfg.link_cfg[1].link_vif.sb_dropped == answered) continue;

      // No other checker receives this request, as it never gets to the wires
      if (!cfg.log[0].sent_since(ANSWER, start)) begin
        if (!too_soon)
          `uvm_error("waiting_remote_again",
            "expected die B to wait for its answer, it requested Active again")
        too_soon = 1;
        continue;
      end
      answer_for_die_a();
      answered++;
    end
    `uvm_info("waiting_remote", $sformatf(
      {"the answer was %s before the Retrain, FDI is in %s and %s %0.2f us ",
       "after it, die B repeated its request %0d times"}, case_name,
      p_sequencer.m_fdi_monitor[0].status.name(),
      p_sequencer.m_fdi_monitor[1].status.name(), ($realtime - retrained) / 1us,
      cfg.link_cfg[1].link_vif.sb_dropped), UVM_LOW)
    foreach (cfg.log[i])
      if (!fdi_is_up(i))
        `uvm_error("waiting_remote_down", $sformatf(
          "expected FDI of %s in ACTIVE after the Retrain, it is in %s",
          ucie_env_cfg::die_name(i), p_sequencer.m_fdi_monitor[i].status.name()))
    for (int die = 0; die < NUM_DIES; die++) begin
      status = ucie_status_seq::type_id::create("status");
      start_on(die, status);
      if (status.timed_out)
        `uvm_error("waiting_remote_timeout", $sformatf(
          "expected no Adapter Timeout on %s", ucie_env_cfg::die_name(die)))
    end
  endtask

  local task answer_for_die_a();
    sb_packet packet = sb_packet::type_id::create("packet");
    packet.header = sb_packet::vendor_message(SAY_ACTIVE, '0, TO_ADAPTER);
    packet.fix_parity();
    p_sequencer.m_answer_checker[0].note_lost_request(ACTIVE_KIND);
    cfg.link_cfg[0].link_vif.sb_extra.push_back(packet.raw());
  endtask

  local function bit fdi_is_up(int die);
    return p_sequencer.m_fdi_monitor[die].status == FdiStateActive;
  endfunction
endclass
