// Die B's capabilities never arrive, and the link goes through a Retrain while
// die A waits for them. The timer of the exchange stops while RDI isn't in
// Active and continues afterwards. The Retrain occurs after more than half of
// the time, so that a timer that restarted from 0 would end too late.
//
// Die A's capabilities are also held back, so that neither die gets past the
// exchange. In the part "asked" they aren't, and die B has sent its request for
// Active before the Retrain.
class ucie_exchange_retrain_vseq extends ucie_link_vseq;
  // Cycles of the 800 MHz clock that replace the 8 ms of the spec
  localparam int unsigned WAIT_CYCLES   = 16000;
  localparam realtime     SHORTEST      = WAIT_CYCLES * CYCLE;
  localparam realtime     LONGEST       = 1.5 * SHORTEST;
  localparam realtime     RETRAIN_AFTER = 0.7 * SHORTEST;
  localparam realtime     GIVE_UP       = 2.5 * SHORTEST;

  // Both dies' clocks may be off by the reference's 300 ppm and the chip
  // clock's 100 ppm
  localparam real     FAST      = 1.0 - 400.0e-6;
  localparam realtime LOOK_TIME = 10ns;

  // Enough clocks at any rate, and much shorter than a Retrain
  localparam realtime     NOTHING_TIME  = 100ns;

  // Message code and subcode of the advertised capabilities
  localparam logic [15:0] CAPABILITIES  = 16'h0100;

  // Code in Header Log 2 for a timeout of the exchange
  localparam logic [3:0]  EXCHANGE      = 4'b0001;

  `uvm_object_utils(ucie_exchange_retrain_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  protected virtual task train_links(bit again);
    virtual link_if link_vif = cfg.link_cfg[1].link_vif;
    hold_offer(1);
    if (!cfg.wants_only("asked")) hold_offer(0);
    p_sequencer.m_down_checker[0].link_error_ok = 1;
    fork
      super.train_links(again);
      begin
        retrain_and_wait(link_vif);
        foreach (cfg.log[i]) cfg.log[i].taken_down = 1;
      end
    join
    foreach (cfg.link_cfg[i]) cfg.link_cfg[i].link_vif.release_packets();

    // Next link has the usual time and no reason for a LinkError
    p_sequencer.m_down_checker[0].link_error_ok = 0;
    cfg.adapter_timeout[0]                      = -1;
  endtask

  // All messages after the capabilities may pass
  local function void hold_offer(int die);
    virtual link_if link_vif = cfg.link_cfg[die].link_vif;
    link_vif.hold_packets(
      sb_packet::match_message(sb_packet::OP_MSG_DATA, CAPABILITIES),
      sb_packet::message_bits());
    link_vif.sb_let_pass = 1;
  endfunction

  // Die B's Adapter requests the Retrain from its Physical Layer without a
  // cause on the link
  local task retrain_and_wait(virtual link_if link_vif);
    ucie_status_seq status  = ucie_status_seq::type_id::create("status");

    // With a gated clock there was a link before this one
    realtime     earlier = cfg.phy_log_vif[0].time_active();
    int unsigned stays   = cfg.phy_log_vif[0].active_stays;
    realtime     start   = $realtime;
    realtime     elapsed;
    while (cfg.phy_log_vif[0].time_active() - earlier < RETRAIN_AFTER &&
           $realtime - start < cfg.train_limit) #(LOOK_TIME);
    cfg.phy_log_vif[1].ask_for(FdiStateRetrain);
    while (rdi_state(1) == FdiStateActive && $realtime - start < cfg.train_limit)
      #(LOOK_TIME);

    // Adapter removes its request before it requests Active again. Its own
    // request changed in this way while the forced one hid it from the PHY.
    cfg.phy_log_vif[1].ask_for(FdiStateReset);
    #(NOTHING_TIME);
    cfg.phy_log_vif[1].ask_no_more();
    while (rdi_state(0) != FdiStateLinkError &&
           cfg.phy_log_vif[0].time_active() - earlier < GIVE_UP &&
           $realtime - start < cfg.train_limit) #(LOOK_TIME);
    elapsed = cfg.phy_log_vif[0].time_active() - earlier;
    stays   = cfg.phy_log_vif[0].active_stays - stays;
    if (stays != 2 || !link_vif.sb_stopped)
      `uvm_error("exchange_retrain_case", $sformatf(
        {"expected one Retrain during the exchange, RDI was in ACTIVE %0d ",
         "times, capabilities held %b"}, stays, link_vif.sb_stopped))
    `uvm_info("exchange_retrain", $sformatf(
      "die A's RDI was in ACTIVE for %0.2f us, %0d times",
      elapsed / 1us, stays), UVM_LOW)
    if (elapsed < SHORTEST * FAST || elapsed > LONGEST)
      `uvm_error("exchange_retrain_time", $sformatf(
        {"expected die A to give up after %0.2f to %0.2f us in ACTIVE, ",
         "it took %0.2f us"},
        SHORTEST / 1us, LONGEST / 1us, elapsed / 1us))
    #(DOWN_REST);
    start_on(0, status);
    if (!status.timed_out || status.reason != EXCHANGE || status.link_status)
      `uvm_error("exchange_retrain_bit", $sformatf(
        {"expected the Adapter Timeout bit with reason %b and no link, got ",
         "bit %b, reason %b and link status %b"}, EXCHANGE, status.timed_out,
        4'(status.reason), status.link_status))
  endtask
endclass
