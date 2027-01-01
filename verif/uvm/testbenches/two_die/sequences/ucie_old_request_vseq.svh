// Both dies agree on Disabled or LinkReset while die A still waits for the
// message that makes its link active, which is the answer to its own request or
// die B's request. RDI follows late, as die B's Physical Layer uses nearly all
// of its time. The timeout of the old wait occurs in between. That wait has
// ended, so the link has to stay in the agreed state and may not go to
// LinkError.
//
// Die B's message for Active is lost permanently. For die A this is a remote
// whose Protocol Layer wasn't ready before the link went down. A die B whose
// own request for Active is lost waits for the answer to it and can't request
// to go down, so the testbench sends the request in its place.
//
// In the part "slow_receiver" die A's own Protocol Layer delays FDI. It keeps
// its receiver open for longer than the old wait lasts. In the "exchange" parts
// the pending wait is the one for die B's capabilities.
class ucie_old_request_vseq extends ucie_link_vseq;
  typedef struct {
    string       name;
    logic [15:0] missing;
    link_down_e  down;
    bit          slow;
  } case_t;

  // Cycles of the 800 MHz clock that replace the 8 ms of the spec, for the
  // Adapter and for the Physical Layer
  localparam int unsigned WAIT_CYCLES = 16000;
  localparam realtime     SHORTEST    = WAIT_CYCLES * CYCLE;
  localparam realtime     LONGEST     = 1.5 * SHORTEST;

  // Late enough for RDI's own time to end after the latest end of the old wait
  localparam realtime ASK_AFTER = 0.7 * SHORTEST;
  localparam realtime ANSWER_AT = LONGEST + 0.05 * SHORTEST;
  localparam realtime LOOK_TIME = 10ns;

  localparam string       REQUEST     = "LinkMgmt.Adapter0.Req.Active";

  // Request 01h and answer 02h of the Physical Layers, which only the source
  // separates from those of the Adapters
  localparam logic [15:0] RDI_EITHER = 16'hFCFF;
  localparam logic [2:0]  FROM_PHY   = 3'b010;
  localparam logic [2:0]  TO_ADAPTER = 3'b101;

  // Codes of the messages between the Adapters
  localparam logic [15:0] ACTIVE_ANSWER  = 16'h0401;
  localparam logic [15:0] ACTIVE_REQUEST = 16'h0301;
  localparam logic [15:0] CAPABILITIES   = 16'h0100;
  localparam logic [15:0] DOWN_REQUEST   = 16'h0300;
  localparam logic [15:0] DOWN_ANSWER    = 16'h0400;

  localparam case_t CASES [7] = '{
    '{"answer_disabled",    ACTIVE_ANSWER,  LinkDownDisabled, 0},
    '{"answer_linkreset",   ACTIVE_ANSWER,  LinkDownReset,    0},
    '{"request_disabled",   ACTIVE_REQUEST, LinkDownDisabled, 0},
    '{"request_linkreset",  ACTIVE_REQUEST, LinkDownReset,    0},
    '{"slow_receiver",      ACTIVE_ANSWER,  LinkDownReset,    1},
    '{"exchange_disabled",  CAPABILITIES,   LinkDownDisabled, 0},
    '{"exchange_linkreset", CAPABILITIES,   LinkDownReset,    0}};

  protected case_t current_case;

  `uvm_object_utils(ucie_old_request_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    bit again;
    cfg.adapter_timeout[0] = WAIT_CYCLES;
    fork
      start_memories();
    join_none
    foreach (CASES[i]) if (runs(CASES[i].name)) begin
      current_case = CASES[i];
      `uvm_info("old_request", {current_case.name, " starts"}, UVM_LOW)
      if (!again) bring_up();
      else begin
        hold_in_reset();
        train_links(1);
      end
      again = 1;
    end
    cfg.adapter_timeout[0] = -1;
  endtask

  protected virtual task train_links(bit again);
    virtual link_if link_vif = cfg.link_cfg[1].link_vif;
    realtime        start    = $realtime;
    lose_and_hold(link_vif);
    fork
      super.train_links(again);
      begin
        if (current_case.missing == CAPABILITIES)
          while (rdi_state(0) != FdiStateActive || !cfg.link_cfg[0].link_vif.sb_stopped)
            #(LOOK_TIME);
        else
          while (!cfg.log[0].sent_since(REQUEST, start)) #(LOOK_TIME);
        go_down(link_vif);
        foreach (cfg.log[i]) cfg.log[i].taken_down = 1;
      end
    join
    link_vif.release_packets();
    drop_late_offer();
    cfg.link_cfg[0].link_vif.release_packets();
    request(1, LinkDownStays);
  endtask

  // Message for Active is lost, and the messages of die B's Physical Layer
  // about going down are held
  local function void lose_and_hold(virtual link_if link_vif);
    logic [SB_PACKET_BITS-1:0] match, care;
    if (current_case.missing == CAPABILITIES) hold_offer();
    link_vif.drop_packets(
      sb_packet::match_message(current_case.missing == CAPABILITIES ?
                               sb_packet::OP_MSG_DATA : sb_packet::OP_MSG,
                               current_case.missing),
      sb_packet::message_bits());
    match = sb_packet::match_message(sb_packet::OP_MSG,
                                     down_code());
    care  = sb_packet::match_message('1, RDI_EITHER);
    match[sb_packet::SOURCE_BIT +: 3] = FROM_PHY;
    care[sb_packet::SOURCE_BIT +: 3]  = '1;
    link_vif.hold_packets(match, care);
  endfunction

  // Die B also has to wait for die A's capabilities. Otherwise it would have a
  // request for Active pending when the testbench sends one in its place
  local function void hold_offer();
    virtual link_if link_vif = cfg.link_cfg[0].link_vif;
    link_vif.hold_packets(
      sb_packet::match_message(sb_packet::OP_MSG_DATA, CAPABILITIES),
      sb_packet::message_bits());
    link_vif.sb_let_pass = 1;
  endfunction

  // End of the link cancels them. No other packet is on the wires
  local task drop_late_offer();
    if (current_case.missing != CAPABILITIES) return;
    cfg.link_cfg[0].link_vif.lose_packets();
    #(DOWN_REST);
  endtask

  // Returns the code of LinkReset or Disabled, as used in every message about
  // them
  local function logic [15:0] down_code();
    return current_case.down == LinkDownReset ? 16'h0009 : 16'h000C;
  endfunction

  // Die B never sent this request, so the answer has to be removed
  local task ask_on_wire(virtual link_if link_vif);
    sb_packet packet = sb_packet::type_id::create("packet");
    realtime  start  = $realtime;
    cfg.link_cfg[0].link_vif.drop_packets(
      sb_packet::match_message(sb_packet::OP_MSG, DOWN_ANSWER | down_code()),
      sb_packet::message_bits());
    if (current_case.missing == CAPABILITIES) hold_offer();
    packet.header = sb_packet::vendor_message(DOWN_REQUEST | down_code(), '0,
                                              TO_ADAPTER);
    packet.fix_parity();
    link_vif.sb_extra.push_back(packet.raw());
    while (cfg.link_cfg[0].link_vif.sb_dropped == 0 &&
           $realtime - start < DOWN_LIMIT) #(LOOK_TIME);
    if (cfg.link_cfg[0].link_vif.sb_dropped == 0)
      `uvm_error("old_request_answer", $sformatf(
        "expected an answer to the request for %s, actual none", current_case.down.name()))
    else p_sequencer.m_down_checker[0].note_lost_answer(current_case.down);
  endtask

  protected virtual task go_down(virtual link_if link_vif);
    ucie_timeout_seq times  = ucie_timeout_seq::type_id::create("times");
    ucie_status_seq  status = ucie_status_seq::type_id::create("status");

    // Start of the old wait
    realtime           sent   = current_case.missing == CAPABILITIES ? $realtime :
                                cfg.log[0].sent_at[REQUEST] +
                                SB_PACKET_BITS * CYCLE;
    fdi_state_e        rest   = rest_state(current_case.down);
    string             asks   = current_case.down == LinkDownReset ?
      "LinkMgmt.RDI.Req.LinkReset" : "LinkMgmt.RDI.Req.Disable";
    realtime both_from;
    bit      kept = 1;
    times.cycles = WAIT_CYCLES;
    start_on(0, times);
    wait_until(sent + ASK_AFTER);
    if (current_case.slow) p_sequencer.m_fdi_monitor[0].fdi_vif.keeps_open = 1;
    if (current_case.missing == ACTIVE_ANSWER) request(1, current_case.down);
    else ask_on_wire(link_vif);
    if (current_case.slow) keep_receiver_open(sent);
    while (!current_case.slow && $realtime < sent + ANSWER_AT && kept) begin
      if (both_from == 0 && is_between(rest)) both_from = $realtime;
      if (both_from > 0) kept = is_between(rest);
      if (kept) #(LOOK_TIME);
    end
    if (!kept)
      `uvm_error("fdi_waits_for_remote_answer", $sformatf(
        {"expected FDI in %s and RDI in ACTIVE until die B answers, they are ",
         "in %s and %s %0.2f us after the request for Active"}, rest.name(),
        p_sequencer.m_fdi_monitor[0].status.name(), rdi_state(0).name(),
        ($realtime - sent) / 1us))

    // Situation under test. Without it the run has no result.
    else if (!current_case.slow && (both_from == 0 || both_from > sent + SHORTEST ||
             link_vif.sb_dropped == 0 || !link_vif.sb_stopped ||
             !cfg.log[0].sent_since(asks, sent) ||
             $realtime - cfg.log[0].sent_at[asks] > SHORTEST))
      `uvm_error("old_request_case", $sformatf(
        {"expected FDI in %s and RDI in ACTIVE as the old wait ends, FDI is ",
         "in %s, both since %0.2f us, request at %0.2f us, %0d messages lost, ",
         "held %b"}, rest.name(), p_sequencer.m_fdi_monitor[0].status.name(),
        both_from / 1us, sent / 1us, link_vif.sb_dropped, link_vif.sb_stopped))
    else if (!current_case.slow)
      `uvm_info("old_request", $sformatf(
        {"%s, FDI in %s and RDI in ACTIVE from %0.2f to %0.2f us after the ",
         "request, the old wait ends from %0.2f to %0.2f us"}, current_case.name,
        rest.name(), (both_from - sent) / 1us, ($realtime - sent) / 1us,
        SHORTEST / 1us, LONGEST / 1us), UVM_LOW)
    link_vif.release_packets();
    #(DOWN_REST);
    check_states(0, rest);
    start_on(0, status);
    if (status.timed_out)
      `uvm_error("old_request_bit", $sformatf(
        "expected no Adapter Timeout on the way to %s, got reason %b",
        rest.name(), 4'(status.reason)))
  endtask

  // Adapters have agreed as soon as die A has answered. FDI can't follow
  // before the receiver is closed, and the old wait ends earlier.
  local task keep_receiver_open(realtime sent);
    localparam string AGREES = "LinkMgmt.Adapter0.Rsp.LinkReset";
    bit agreed;
    while ($realtime < sent + ANSWER_AT && rdi_state(0) == FdiStateActive &&
           p_sequencer.m_fdi_monitor[0].status == FdiStateReset) begin
      if ($realtime < sent + SHORTEST)
        agreed = cfg.log[0].sent_since(AGREES, sent);
      #(LOOK_TIME);
    end
    `uvm_info("old_request", $sformatf(
      {"%s, agreed %b, FDI in %s and RDI in %s %0.2f us after the request, ",
       "with the receiver open"}, current_case.name, agreed,
      p_sequencer.m_fdi_monitor[0].status.name(), rdi_state(0).name(),
      ($realtime - sent) / 1us), UVM_LOW)
    if (!agreed)
      `uvm_error("old_request_case",
        "expected the Adapters to agree while the receiver is open")
    if (rdi_state(0) != FdiStateActive || !(p_sequencer.m_fdi_monitor[0].status inside
        {FdiStateReset, rest_state(current_case.down)}))
      `uvm_error("fdi_waits_for_remote_answer", $sformatf(
        {"expected FDI in RESET or %s and RDI in ACTIVE, they are in %s ",
         "and %s"}, rest_state(current_case.down).name(),
        p_sequencer.m_fdi_monitor[0].status.name(), rdi_state(0).name()))

    // Situation under test is a wait that ends while FDI still waits for
    // its receiver
    else if (p_sequencer.m_fdi_monitor[0].status != FdiStateReset)
      `uvm_error("old_request_case", $sformatf(
        "expected FDI to wait for its receiver, it went on to %s",
        p_sequencer.m_fdi_monitor[0].status.name()))
    p_sequencer.m_fdi_monitor[0].fdi_vif.keeps_open = 0;
  endtask

  protected function bit is_between(fdi_state_e rest);
    return p_sequencer.m_fdi_monitor[0].status == rest && rdi_state(0) == FdiStateActive;
  endfunction

  local task wait_until(realtime moment);
    if ($realtime < moment) #(moment - $realtime);
  endtask
endclass
