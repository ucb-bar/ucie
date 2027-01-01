// PHY detects that the link is down and lowers pl_inband_pres, but stays in
// Active for longer than the message timeout of the Adapter. A request for
// Active that arrived before must not count as missing, and one that never
// arrived still must
class adapter_lost_presence_sequence extends adapter_base_sequence;
  typedef enum int {MomentLinkInUse, MomentHandshakeJustDone, MomentRequestMissing} moment_e;

  localparam int unsigned ROUNDS = 8;
  localparam int unsigned CLOCKS_MOST = 20;

  realtime timeout;
  realtime clock_period;

  `uvm_object_utils(adapter_lost_presence_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    settle();
    repeat (ROUNDS) begin
      moment_e moment;
      if (!std::randomize(moment)) `uvm_fatal("randomize", "moment")
      `uvm_info("loses_presence", moment.name(), UVM_LOW)
      if (moment != MomentLinkInUse) start_link(moment);
      #($urandom_range(CLOCKS_MOST) * clock_period);
      p_sequencer.rdi_sequencer.cfg.loses_presence = 1;
      stay_active();
      p_sequencer.rdi_sequencer.cfg.loses_presence = 0;
      p_sequencer.partner.withholds[SidebandMsgLinkMgmtAdapter0ReqActive] = 0;
      settle();
    end
  endtask

  // Returns once the Adapter has all it needs, or while it waits for the
  // request
  local task start_link(moment_e moment);
    mailbox #(sideband_packet) heard;
    sideband_packet packet;
    bit has_request = moment == MomentRequestMissing;
    bit has_response;
    p_sequencer.partner.withholds[SidebandMsgLinkMgmtAdapter0ReqActive] = has_request;
    take_link_down();
    heard = p_sequencer.remote_sequencer.listen();
    fork
      ask_for_active();
    join_none
    while (!has_request || !has_response) begin
      heard.get(packet);
      if (packet.direction != SidebandDirectionFromRemote) continue;
      has_request |= packet.message == SidebandMsgLinkMgmtAdapter0ReqActive;
      has_response |= packet.message == SidebandMsgLinkMgmtAdapter0RspActive;
    end
    p_sequencer.remote_sequencer.stop_listening(heard);
  endtask

  local task ask_for_active();
    state_status_e reached;
    request_state(RequestActive, reached);
  endtask

  // Adapter may end the link itself because of the missing request
  local task stay_active();
    fork begin
      fork
        #(2 * timeout);
        wait (is_link_down(p_sequencer.rdi_sequencer.link.status));
      join_any
      disable fork;
    end join
    take_link_down();
  endtask
endclass
