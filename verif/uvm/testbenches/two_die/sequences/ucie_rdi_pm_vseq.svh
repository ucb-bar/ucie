// Remote's Physical Layer requests power management on RDI, which no
// Adapter of this design would cause. The die under test has to refuse in time.
// Meanwhile it may request a retrain or go down itself, with the request still
// pending.
//
// Remote may have one request pending at a time, but its controller has no
// record of the one that the testbench sends. The channel therefore holds back
// its other requests until the refusal has arrived, and releases them directly
// afterwards. The refusal finds no request at the remote's RDI, which has to
// stay in ACTIVE.
class ucie_rdi_pm_vseq extends ucie_link_vseq;
  typedef enum int {
    PmExitAlone, PmExitLocalRetrain, PmExitLocalLinkReset, PmExitLocalDisabled,
        PmExitRemoteRetrain, PmExitRemoteLinkReset,
    PmExitRemoteDisabled
  } pm_exit_e;

  localparam logic [15:0] L1_REQUEST = 16'h0104;
  localparam logic [15:0] L2_REQUEST = 16'h0108;
  localparam logic [2:0]  FROM_PHY   = 3'b010;
  localparam logic [2:0]  TO_PHY     = 3'b110;

  // Every request for RDI has the same message code
  localparam logic [63:0] LINK_REQUEST = (64'h01 << 14) | sb_packet::OP_MSG;
  localparam logic [63:0] ITS_CODE     = (64'hff << 14) | 64'h1f;
  localparam int          SOME_WORDS   = 64;
  localparam int          ROUNDS       = 6;
  localparam realtime     ANSWER_LIMIT = 10us;
  localparam realtime     RETRY_TIME   = 2us;
  localparam realtime     LOOK_TIME    = 10ns;
  localparam realtime     SHORT_LOOK   = 1ns;
  localparam int          MAX_REST_NS  = 1000;

  // Answer is due after one microsecond, and a request of software needs
  // some of this time to reach the wire
  localparam int      MAX_CROSS_NS = 500;

  // From the refusal to the remote's next request, up to a few packets
  localparam int      MAX_BEHIND_NS = 300;

  // States that the Adapter of a die requested with a request of the remote
  // pending. The die may send its own request before or after the refusal.
  local int unsigned wanted_meanwhile [fdi_state_e];

  `uvm_object_utils(ucie_rdi_pm_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    pm_exit_e ways [$];
    pm_exit_e way;
    num_words = SOME_WORDS;
    fork
      start_memories();
    join_none
    bring_up_and_check();
    way = way.first();
    repeat (way.num()) begin
      if (way != PmExitAlone) ways.push_back(way);
      if (way inside {PmExitLocalRetrain, PmExitRemoteRetrain}) ways.push_back(way);
      way = way.next();
    end
    foreach (p_sequencer.regs[i]) begin
      if (!links_up()) return;
      fork
        send_traffic();
        repeat (ROUNDS) ask(i, PmExitAlone);
      join
      ways.shuffle();
      foreach (ways[w]) if (links_up()) ask(i, ways[w]);
    end
    if (links_up()) send_traffic();
    check_cases();
  endtask

  protected function sb_packet new_request();
    sb_packet packet = sb_packet::type_id::create("packet");
    packet.header = sb_packet::vendor_message(
      $urandom_range(1) ? L1_REQUEST : L2_REQUEST, '0, TO_PHY);
    packet.header[sb_packet::SOURCE_BIT +: 3] = FROM_PHY;
    packet.fix_parity();
    return packet;
  endfunction

  // One request for the die, with activity in parallel
  local task ask(int die, pm_exit_e way);
    int remote_die = NUM_DIES - 1 - die;
    int asks       = way inside {PmExitRemoteRetrain, PmExitRemoteLinkReset,
                                          PmExitRemoteDisabled} ? remote_die : die;
    virtual link_if link_vif = cfg.link_cfg[remote_die].link_vif;
    rdi_pm_checker  chk      = p_sequencer.m_rdi_pm_checker[die];
    int unsigned    earlier  = chk.asked;
    sb_packet       packet   = new_request();
    p_sequencer.m_pm_checker[remote_die].asks_on_rdi = 1;
    p_sequencer.unheard[remote_die].unasked          = rdi_pm_checker::REFUSAL;
    link_vif.hold_packets(LINK_REQUEST, ITS_CODE);
    link_vif.sb_extra.push_back(packet.raw());
    wait_for(chk, earlier);
    `uvm_info("rdi_pm", $sformatf("%s receives a request, %s",
      ucie_env_cfg::die_name(die), way.name()), UVM_LOW)
    fork
      watch_wish(die, chk);
      begin
        wait_for_answer(chk);
        #($urandom_range(MAX_BEHIND_NS) * 1ns);
        link_vif.relay_packets();
      end
      begin
        if (way != PmExitAlone) #($urandom_range(MAX_CROSS_NS) * 1ns);
        case (way)
          PmExitLocalRetrain, PmExitRemoteRetrain:     retrain(asks);
          PmExitLocalLinkReset, PmExitRemoteLinkReset: reset_link(asks);
          PmExitLocalDisabled, PmExitRemoteDisabled:   reset_link(asks, LinkDownDisabled);
          default: ;
        endcase
      end
    join
    link_vif.release_packets();
    if (way inside {PmExitLocalLinkReset, PmExitRemoteLinkReset, PmExitLocalDisabled,
        PmExitRemoteDisabled})
      restart_link(asks);
    if (way == PmExitAlone)
      for (int i = 0; i < NUM_DIES; i++) check_states(i, FdiStateActive);
    #(RETRY_TIME + $urandom_range(MAX_REST_NS) * 1ns);
    p_sequencer.m_pm_checker[remote_die].asks_on_rdi = 0;
    p_sequencer.unheard[remote_die].unasked          = "";
  endtask

  // Observes the pins of RDI, as the die may hold its request back until the
  // refusal is sent
  local task watch_wish(int die, rdi_pm_checker chk);
    virtual phy_log_if phy_log_vif = cfg.phy_log_vif[die];
    logic [3:0]        shown       = phy_log_vif.rdi_request;
    realtime           start       = $realtime;
    while (chk.is_asked() && $realtime - start < ANSWER_LIMIT) begin
      if (phy_log_vif.rdi_request !== shown) begin
        shown = phy_log_vif.rdi_request;
        wanted_meanwhile[fdi_state_e'(shown)]++;
      end
      #(SHORT_LOOK);
    end
  endtask

  // Each exit from Active has to have been requested with a request pending
  local function void check_cases();
    fdi_state_e ways_out [3] = '{FdiStateRetrain, FdiStateLinkReset, FdiStateDisabled};
    foreach (ways_out[i]) begin
      if (!wanted_meanwhile.exists(ways_out[i]))
        `uvm_error("rdi_pm_case", $sformatf(
          "expected an Adapter to request %s with a request pending, actual none",
          ways_out[i].name()))
    end
  endfunction

  protected task wait_for(rdi_pm_checker chk, int unsigned earlier);
    realtime start = $realtime;
    while (chk.asked == earlier && $realtime - start < ANSWER_LIMIT)
      #(LOOK_TIME);
    if (chk.asked == earlier)
      `uvm_error("rdi_pm_sent_case",
        "expected the request on the wire, it isn't")
  endtask

  protected task wait_for_answer(rdi_pm_checker chk);
    realtime start = $realtime;
    while (chk.is_asked() && $realtime - start < ANSWER_LIMIT) #(LOOK_TIME);
    if (chk.is_asked())
      `uvm_error("rdi_pm_no_answer", $sformatf(
        "expected an answer to the request on RDI, actual none in %0.0f us",
        ANSWER_LIMIT / 1us))
  endtask

  protected task retrain(int die);
    ucie_retrain_seq redo [NUM_DIES];
    foreach (redo[i]) redo[i] = ucie_retrain_seq::type_id::create(
      $sformatf("redo[%0d]", i));
    fork
      serve_retrain(die, redo[die], 1);
      serve_retrain(NUM_DIES - 1 - die, redo[NUM_DIES - 1 - die], 0);
    join
    check_rate();
  endtask
endclass
