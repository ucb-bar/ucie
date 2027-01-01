// Remote omits one message, so the Adapter has to give up. After that the
// remote sends all messages again and the link has to come up
class adapter_timeout_sequence extends adapter_base_sequence;
  rand sideband_msg_e missing;

  // Each of them restarts the wait
  rand int unsigned stalls;

  // Time that the Adapter waits before it gives up, with 0 for no limit, and
  // the period of a clock
  realtime timeout;
  realtime clock_period;

  localparam int unsigned STALLS_MOST = 3;
  localparam int unsigned LAST_CLOCKS = 40;
  localparam realtime ENDLESS_WAIT = 60us;

  constraint a_message_the_adapter_needs_c {
    missing inside {SidebandMsgAdvCapAdapter, SidebandMsgLinkMgmtAdapter0ReqActive,
                    SidebandMsgLinkMgmtAdapter0RspActive,
                    SidebandMsgLinkMgmtAdapter0RspLinkReset,
                    SidebandMsgLinkMgmtAdapter0RspDisable,
                    SidebandMsgLinkMgmtAdapter0RspPmnak};
  }
  constraint a_few_stalls_c { stalls <= STALLS_MOST; }

  // Set by a test whose wait is so long that it has to be the only one
  bit is_long;
  constraint one_whole_wait_c {
    is_long -> stalls == 0 && missing != SidebandMsgLinkMgmtAdapter0RspPmnak;
  }

  // Set by a test that only needs the capability messages
  bit stalls_exchange;
  constraint an_exchange_with_stalls_c {
    stalls_exchange -> missing == SidebandMsgAdvCapAdapter && stalls != 0;
  }

  // Set by a test in which a Stall of this message arrives just before the wait
  // ends
  localparam int unsigned AIM_CLOCKS = 14;
  int unsigned lead_least = 0;
  int unsigned lead_most = AIM_CLOCKS;
  sideband_msg_e last_stall = SidebandMsgUndefined;

  // Set by a test that needs one of the two waits
  bit withholds_offer;
  bit withholds_response;
  constraint one_wait_c {
    withholds_offer -> missing == SidebandMsgAdvCapAdapter;
    withholds_response -> missing inside {SidebandMsgLinkMgmtAdapter0RspActive,
                                          SidebandMsgLinkMgmtAdapter0RspLinkReset,
                                          SidebandMsgLinkMgmtAdapter0RspDisable};
  }

  // Adapter may refuse a power management state without a request to the
  // remote
  local bit was_refused;
  protected bit is_over;

  `uvm_object_utils(adapter_timeout_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    `uvm_info("missing", $sformatf("%s after %0d stalls", missing.name(),
                                   stalls), UVM_LOW)
    p_sequencer.partner.withholds[missing] = 1;
    prepare_link();
    fork
      begin
        use_link();
        settle();
      end
      if (timeout != 0) disturb_wait();
      begin
        wait_for_consequence();
        is_over = 1;
        p_sequencer.partner.withholds[missing] = 0;
        let_go();
      end
    join
  endtask

  protected virtual task prepare_link();
    take_link_down();
  endtask

  // Without a timeout nothing may happen, so the PHY has to end the link
  local task wait_for_consequence();
    if (timeout == 0) begin
      #ENDLESS_WAIT;
      command_phy(StatusLinkReset);
      return;
    end
    wait (p_sequencer.rdi_sequencer.link.status != StatusLinkError);
    fork begin
      fork
        p_sequencer.rdi_sequencer.link.wait_for_status(StatusLinkError);
        wait (was_refused);
      join_any
      disable fork;
    end join
  endtask

  // Without a link FDI goes down alone, without a request to the remote. FDI
  // may still show the Active of the old link
  protected virtual task use_link();
    state_status_e reached;
    wait (!layer_types_pkg::is_active(p_sequencer.fdi_sequencer.link.status));
    if (missing inside {SidebandMsgLinkMgmtAdapter0RspLinkReset,
                        SidebandMsgLinkMgmtAdapter0RspDisable,
                        SidebandMsgLinkMgmtAdapter0RspPmnak})
      do request_state(RequestActive, reached);
      while (reached != StatusActive);
    prepare_request();
    if (missing == SidebandMsgLinkMgmtAdapter0RspLinkReset)
      request_state(RequestLinkReset, reached);
    else if (missing == SidebandMsgLinkMgmtAdapter0RspDisable)
      request_state(RequestDisabled, reached);
    else if (missing == SidebandMsgLinkMgmtAdapter0RspPmnak) begin
      request_state($urandom_range(1) ? RequestL1 : RequestL2, reached);
      was_refused = reached == StatusActivePmnak;
    end
  endtask

  // For events that have to occur in Active, before the request that gets no
  // answer
  protected virtual task prepare_request();
  endtask

  // Last Stall may arrive in any clock around the end of the wait
  protected virtual task disturb_wait();
    if (stalls == 0) return;
    wait_for_start();
    while (stalls != 0 && !is_over) begin
      wait_for_a_while();
      if (is_over) return;
      send_stall(stalled_message());
      stalls--;
    end
  endtask

  protected task send_stall(sideband_msg_e message);
    sideband_stall_sequence stall =
        sideband_stall_sequence::type_id::create("stall");
    stall.message = message;
    stall.start(p_sequencer.remote_sequencer, this);
  endtask

  local task wait_for_a_while();
    int unsigned clocks = int'(timeout / clock_period);
    int unsigned least = clocks / 2;
    if (last_stall != SidebandMsgUndefined) begin
      #((clocks - $urandom_range(lead_most, lead_least)) * clock_period);
      return;
    end
    if ($urandom_range(1)) least = clocks - LAST_CLOCKS;
    #($urandom_range(clocks, least) * clock_period);
  endtask

  // All capability messages belong to one exchange, so any of them is suitable
  protected function sideband_msg_e stalled_message();
    if (last_stall != SidebandMsgUndefined) return last_stall;
    if (missing != SidebandMsgAdvCapAdapter) return missing;
    randcase
      1: return SidebandMsgAdvCapAdapter;
      1: return SidebandMsgFinCapAdapter;
      1: return SidebandMsgAdvCapCxl;
      1: return SidebandMsgFinCapCxl;
      1: return SidebandMsgMultiProtAdvCapAdapter;
      1: return SidebandMsgMultiProtFinCapAdapter;
    endcase
  endfunction

  // Wait begins with the exchange, or with the request of the Adapter
  protected virtual task wait_for_start();
    mailbox #(sideband_packet) heard;
    if (missing == SidebandMsgAdvCapAdapter) begin
      p_sequencer.rdi_sequencer.link.wait_for_status(StatusActive);
      return;
    end
    heard = p_sequencer.remote_sequencer.listen();
    fork begin
      fork
        wait_for_request(heard);
        wait (is_over);
      join_any
      disable fork;
    end join
    p_sequencer.remote_sequencer.stop_listening(heard);
  endtask

  local task wait_for_request(mailbox #(sideband_packet) heard);
    sideband_packet packet;
    do heard.get(packet);
    while (packet.direction == SidebandDirectionFromRemote || !starts_wait(packet.message));
  endtask

  // Our own request is sent before the wait for the remote's request
  local function bit starts_wait(sideband_msg_e message);
    if (missing == SidebandMsgLinkMgmtAdapter0ReqActive)
      return message == SidebandMsgLinkMgmtAdapter0ReqActive;
    return sideband_message_table::get().answers(missing, message);
  endfunction
endclass
