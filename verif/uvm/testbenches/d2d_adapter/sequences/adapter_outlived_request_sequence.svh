// One of our requests gets no answer. The remote requests an exit when most of
// its time has passed, both dies agree, and the PHY follows late. An Active
// request has no meaning any more by then and may not end in a timeout. An exit
// request still needs its answer
class adapter_outlived_request_sequence extends adapter_base_sequence;
  typedef enum int {RequestActiveUnanswered, RequestMissingFromRemote, RequestExitUnanswered}
      request_e;

  localparam int unsigned ROUNDS = 6;

  // In percent of the timeout. The time until the remote requests the exit, and
  // the time that the PHY stays after that. Their sum exceeds one timeout, and
  // the PHY has a whole one. Where the Adapter has to give up, the PHY stays
  // far longer
  localparam int unsigned OPEN_LEAST = 45;
  localparam int unsigned OPEN_MOST = 85;
  localparam int unsigned STAY_LEAST = 70;
  localparam int unsigned STAY_MOST = 90;
  localparam int unsigned STAY_TOO_LONG = 300;

  // Set by the test
  int unsigned timeout_cycles;
  realtime clock_period;

  local request_e request;

  `uvm_object_utils(adapter_outlived_request_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    request_e requests[] = '{RequestActiveUnanswered, RequestMissingFromRemote,
                             RequestExitUnanswered};
    situation_log::expect_one("active_request_outlived");
    situation_log::expect_one("exit_request_timed_out");
    for (int unsigned i = 0; i < ROUNDS; i++) begin
      if (i % requests.size() == 0) requests.shuffle();
      request = requests[i % requests.size()];
      settle();
      outlive_request();
    end
    settle();
  endtask

  local task outlive_request();
    random_delay transition = p_sequencer.rdi_sequencer.cfg.transition_delay;
    int unsigned shortest = transition.minimum;
    int unsigned longest = transition.maximum;
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    sideband_msg_e way_down = pick_exit();
    int unsigned stay = request == RequestExitUnanswered
        ? STAY_TOO_LONG : $urandom_range(STAY_MOST, STAY_LEAST);
    realtime asked_at;
    `uvm_info("outlived", $sformatf("%s, %s, the PHY stays %0d percent",
                                    request.name(), way_down.name(), stay),
              UVM_LOW)
    make_request();
    asked_at = $realtime;
    #(share($urandom_range(OPEN_MOST, OPEN_LEAST)) * clock_period);
    transition.set_range(share(stay), share(stay));
    ask_remote(way_down, 0);
    wait (is_link_down(rdi.status));
    transition.set_range(shortest, longest);
    p_sequencer.partner.withholds.delete();
    note_end(rdi.status, $realtime - asked_at);
    wait fork;
  endtask

  // Ends once the request has left
  local task make_request();
    mailbox #(sideband_packet) heard = p_sequencer.remote_sequencer.listen();
    sideband_packet packet;
    sideband_msg_e awaited = SidebandMsgLinkMgmtAdapter0ReqActive;
    state_request_e goal = RequestActive;
    sideband_msg_e missing = request == RequestMissingFromRemote
        ? SidebandMsgLinkMgmtAdapter0ReqActive : SidebandMsgLinkMgmtAdapter0RspActive;
    if (request == RequestExitUnanswered) begin
      awaited = pick_exit();
      missing = sideband_message_table::get().response_to(awaited);
      goal = awaited == SidebandMsgLinkMgmtAdapter0ReqDisable ? RequestDisabled
                                                      : RequestLinkReset;
    end
    p_sequencer.partner.withholds[missing] = 1;
    if (goal == RequestActive) begin
      if ($urandom_range(1)) take_link_down();
      else command_phy(StatusRetrain);
    end
    fork
      begin
        state_status_e reached;
        request_state(goal, reached);
      end
    join_none
    do heard.get(packet);
    while (packet.direction != SidebandDirectionToRemote || packet.message != awaited);
    p_sequencer.remote_sequencer.stop_listening(heard);
  endtask

  local function sideband_msg_e pick_exit();
    return $urandom_range(1) ? SidebandMsgLinkMgmtAdapter0ReqLinkReset
                             : SidebandMsgLinkMgmtAdapter0ReqDisable;
  endfunction

  local function int unsigned share(int unsigned percent);
    return timeout_cycles * percent / 100;
  endfunction

  local function void note_end(logic [3:0] status, realtime lasted);
    if (request == RequestExitUnanswered) begin
      if (status == StatusLinkError)
        situation_log::note("exit_request_timed_out");
    end else if (status != StatusLinkError &&
                 lasted > timeout_cycles * clock_period)
      situation_log::note("active_request_outlived");
  endfunction
endclass
