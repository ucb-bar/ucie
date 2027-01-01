// The remote requests power management, the parity feature and an exit at once,
// while the PHY withholds the credits for the answers. So the Adapter owes
// several answers as the next request arrives, as the link retrains and as it
// ends
class adapter_request_burst_sequence extends adapter_base_sequence;
  typedef enum int {EventLinkStays, EventPhyRetrains, EventPhyFails, EventPhyEntersLinkReset,
                EventProtocolFails} event_e;

  localparam int unsigned ROUNDS = 25;

  // Number of answers that may still leave once the burst begins
  localparam int unsigned CREDITS_LEFT_MOST = 2;

  // In clocks. A request for power management is refused some clocks after it
  // arrives, and the next request is to arrive at that time
  localparam int unsigned GAP_MOST = 24;
  localparam int unsigned EVENT_MOST = 80;
  localparam int unsigned HELD_MOST = 200;

  // For a Retrain to begin and to end
  localparam int unsigned RETRAIN_MOST = 4000;

  // Set by the test
  sideband_link_checker link_checker;

  `uvm_object_utils(adapter_request_burst_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    repeat (ROUNDS) begin
      event_e happening;
      settle();
      if (!std::randomize(happening)) `uvm_fatal("randomize", "event")
      `uvm_info("burst", happening.name(), UVM_LOW)
      if ($urandom_range(3) != 0)
        spend_credits($urandom_range(CREDITS_LEFT_MOST));
      if ($urandom_range(1)) keep_bus_busy();
      fork
        send_requests();
        begin
          wait_clocks($urandom_range(EVENT_MOST));
          cause(happening);
        end
        begin
          // The remote requests Active after it, with the other requests still
          // open
          if (happening == EventPhyRetrains && $urandom_range(1)) sit_out_retrain();
          wait_clocks($urandom_range(HELD_MOST));
          if (p_sequencer.rdi_sequencer.cfg.withholds_credits)
            link_checker.restart_response_times();
          let_go();
        end
      join
      settle();
      wait fork;
    end
  endtask

  local task send_requests();
    sideband_msg_e requests[$] = '{
        $urandom_range(1) ? SidebandMsgLinkMgmtAdapter0ReqL1
                          : SidebandMsgLinkMgmtAdapter0ReqL2,
        SidebandMsgParityFeatureReq, SidebandMsgLinkMgmtAdapter0ReqLinkReset};
    if ($urandom_range(1))
      requests.push_back(SidebandMsgLinkMgmtAdapter0ReqDisable);
    requests.shuffle();

    // Exit isn't always among them, as it ends all the others
    if ($urandom_range(1)) void'(requests.pop_back());
    foreach (requests[i]) begin
      if (!p_sequencer.remote_sequencer.has_open_link_request(requests[i]))
        ask_in_background(requests[i]);
      if ($urandom_range(1)) wait_clocks($urandom_range(GAP_MOST));
    end
  endtask

  // Link may end before a request can leave
  local task ask_in_background(sideband_msg_e message);
    fork
      ask_remote(message, 0);
    join_none
  endtask

  local task sit_out_retrain();
    bit has_begun = 0;
    repeat (RETRAIN_MOST) begin
      has_begun |= p_sequencer.rdi_sequencer.link.status == StatusRetrain;
      if (has_begun && p_sequencer.rdi_sequencer.link.status != StatusRetrain) return;
      wait_clocks(1);
    end
  endtask

  // Completions for the remote, which the messages have to wait for
  local task keep_bus_busy();
    fork
      begin
        sideband_register_sequence traffic =
            sideband_register_sequence::type_id::create("traffic");
        if (!traffic.randomize()) `uvm_fatal("randomize", "register accesses")
        traffic.only_reads = 1;
        traffic.start(p_sequencer.remote_sequencer, this);
      end
    join_none
  endtask

  local task cause(event_e happening);
    if (p_sequencer.rdi_sequencer.link.status != StatusActive) return;
    case (happening)
      EventPhyRetrains:        command_phy(StatusRetrain);
      EventPhyFails:           command_phy(StatusLinkError);
      EventPhyEntersLinkReset: command_phy(StatusLinkReset);
      EventProtocolFails:      raise_link_error();
      default:                 ;
    endcase
  endtask
endclass
