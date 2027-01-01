// Holds die B's advertised capabilities back and sends die A the Stall form of
// every capability message in their place. Each one restarts the full time of
// the exchange. In the part "silence" no Stall is sent, and the exchange has to
// time out.
class ucie_exchange_stall_vseq extends ucie_link_vseq;
  localparam int unsigned TIMEOUT_CYCLES = 4000;

  // Time between two Stall messages, slightly less than the timeout
  localparam realtime STALL_TIME = 0.9 * TIMEOUT_CYCLES * CYCLE;
  localparam realtime LOOK_TIME  = 10ns;

  // Code in Header Log 2 for a timeout of the exchange
  localparam logic [3:0] EXCHANGE = 4'b0001;

  // Message code and subcode of the advertised and the final capabilities, for
  // the Adapter, for CXL and for the second stack
  localparam logic [15:0] CAPABILITIES [] = '{
    16'h0100, 16'h0200, 16'h0101, 16'h0201, 16'h0102, 16'h0202};

  `uvm_object_utils(ucie_exchange_stall_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  protected virtual task train_links(bit again);
    virtual link_if link_vif = cfg.link_cfg[1].link_vif;
    link_vif.hold_packets(
      sb_packet::match_message(sb_packet::OP_MSG_DATA, CAPABILITIES[0]),
      sb_packet::message_bits());
    fork
      super.train_links(again);
      begin
        while (!link_vif.sb_stopped) #(LOOK_TIME);
        `uvm_info("stall_message", "die B's capabilities are held back", UVM_LOW)
        if (!cfg.wants_only("silence")) send_stalls(link_vif);
        else check_timeout();
        link_vif.release_packets();
      end
    join
    if (!cfg.wants_only("silence") && links_up()) check_no_timeout();
  endtask

  // Total wait was longer than the timeout, but each part of it ended with
  // a Stall
  local task check_no_timeout();
    ucie_status_seq seq = ucie_status_seq::type_id::create("seq");
    start_on(0, seq);
    if (seq.timed_out)
      `uvm_error("exchange_stalled", $sformatf(
        "expected no Adapter Timeout with a Stall in time, got reason %b",
        seq.reason))
  endtask

  // Without a Stall the exchange ends by its own timeout, and the link goes
  // down
  local task check_timeout();
    ucie_status_seq seq = ucie_status_seq::type_id::create("seq");
    p_sequencer.m_down_checker[0].link_error_ok = 1;
    #(2 * STALL_TIME);
    start_on(0, seq);
    if (!seq.timed_out || seq.reason != EXCHANGE || seq.link_status)
      `uvm_error("exchange_timeout", $sformatf(
        {"expected the Adapter Timeout bit with reason %b and no link, got ",
         "bit %b, reason %b and link status %b"}, EXCHANGE, seq.timed_out,
        seq.reason, seq.link_status))

    // From here on a link that doesn't come up isn't an error. The next link
    // has the usual time and no reason for a LinkError.
    foreach (cfg.log[i]) cfg.log[i].taken_down = 1;
    p_sequencer.m_down_checker[0].link_error_ok = 0;
    cfg.adapter_timeout[0]                      = -1;
  endtask

  local task send_stalls(virtual link_if link_vif);
    foreach (CAPABILITIES[i]) begin
      #(STALL_TIME);
      link_vif.sb_extra.push_back(
        sb_packet::stall_of(link_vif.sb_stopped_header, CAPABILITIES[i]));
      `uvm_info("stall_message", $sformatf("sent a Stall for code 0x%0h",
                                   CAPABILITIES[i]), UVM_LOW)
    end
  endtask
endclass
