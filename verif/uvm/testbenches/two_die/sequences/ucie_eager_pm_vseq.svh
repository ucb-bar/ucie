// Remote's Physical Layer repeats its power management request directly
// after each refusal, although the spec requires it to wait. Meanwhile the die
// under test requests a Retrain. A pending refusal is sent first, but the
// remote's early request must not delay the Retrain any further. The die's own
// request therefore has to be sent before a second refusal.
//
// Design's Adapter never requests power management from its PHY, whatever
// software does, so the testbench sends the requests on the wire.
class ucie_eager_pm_vseq extends ucie_rdi_pm_vseq;
  localparam string OWN_REQUEST = "LinkMgmt.RDI.Req.Retrain";
  localparam int    TRIES       = 5;

  // Retrain is requested at any time during the requests, each of which
  // takes slightly more than a microsecond
  localparam int      MAX_WAIT_NS = 3000;
  localparam realtime LIMIT       = 20us;

  local bit over;

  `uvm_object_utils(ucie_eager_pm_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    num_words = SOME_WORDS;
    fork
      start_memories();
    join_none
    bring_up_and_check();
    foreach (p_sequencer.regs[i])
      repeat (TRIES) if (links_up()) begin
        race(i);
        send_traffic();
      end
  endtask

  local task race(int die);
    int             remote_die = NUM_DIES - 1 - die;
    virtual link_if link_vif   = cfg.link_cfg[remote_die].link_vif;
    over                                             = 0;
    p_sequencer.m_pm_checker[remote_die].asks_on_rdi = 1;
    p_sequencer.unheard[remote_die].unasked          = rdi_pm_checker::REFUSAL;
    link_vif.hold_packets(LINK_REQUEST, ITS_CODE);
    fork
      ask_again(die, link_vif);
      judge(die);
      begin
        #($urandom_range(MAX_WAIT_NS) * 1ns);
        retrain(die);
      end
    join
    link_vif.release_packets();
    #(RETRY_TIME);
    p_sequencer.m_pm_checker[remote_die].asks_on_rdi = 0;
    p_sequencer.unheard[remote_die].unasked          = "";
  endtask

  local task ask_again(int die, virtual link_if link_vif);
    rdi_pm_checker chk = p_sequencer.m_rdi_pm_checker[die];
    while (!over) begin
      int unsigned earlier = chk.asked;
      sb_packet    packet  = new_request();
      realtime     start   = $realtime;
      link_vif.sb_extra.push_back(packet.raw());
      wait_for(chk, earlier);
      while (chk.is_asked() && $realtime - start < LIMIT) #(SHORT_LOOK);
    end
    link_vif.relay_packets();
  endtask

  local task judge(int die);
    rdi_pm_checker     chk         = p_sequencer.m_rdi_pm_checker[die];
    virtual phy_log_if phy_log_vif = cfg.phy_log_vif[die];
    realtime           start       = $realtime;
    realtime           ready;
    int unsigned       refused;
    int unsigned       between;
    bit                sent;
    while (phy_log_vif.retrain_ready_at <= start && $realtime - start < LIMIT)
      #(SHORT_LOOK);
    ready   = phy_log_vif.retrain_ready_at;
    refused = chk.refused;
    while (!sent && $realtime - start < LIMIT) begin
      #(SHORT_LOOK);
      sent = cfg.log[die].sent_since(OWN_REQUEST, start);
      if (!sent) between = chk.refused - refused;
    end
    over = 1;
    if (ready <= start) begin
      `uvm_error("pm_eager_case", $sformatf(
        "expected the Adapter of %s to request a Retrain, actual none",
        ucie_env_cfg::die_name(die)))
      return;
    end
    `uvm_info("pm_eager", $sformatf(
      "%s sent its request %0d ns after its Adapter was ready, after %0d %s",
      ucie_env_cfg::die_name(die), ($realtime - ready) / 1ns, between,
      "refusals"), UVM_LOW)
    if (!sent || between > 1)
      `uvm_error("pm_eager_late", $sformatf(
        {"expected the request of %s for a Retrain ahead of a second refusal, ",
         "actual %0d refusals first"}, ucie_env_cfg::die_name(die), between))
  endtask
endclass
