// Remote has requested a state and gets no response, because a stall takes
// long or this Adapter doesn't request Active. After its own time limit it
// requests LinkError, which is the only case in which it may do so with another
// request open. RDI must follow
class rdi_overtaken_request_test extends rdi_controller_test;
  protected int unsigned rounds = 8;
  localparam int unsigned USUAL_DELAY_MOST = 10;
  localparam int unsigned REST_MOST = 100;

  // Time after the timeout, or after the remote's time for a message
  localparam int unsigned OVERTAKEN_MOST = 60;
  localparam int unsigned HOLD_MORE = 200;

  // Block must have the longer time limit of the two
  localparam int unsigned PATIENCE = 4 * HANDSHAKE_TIMEOUT;

  local held_stall_driver driver;
  local sideband_msg_e requests[$];

  // From a request of the remote to its LinkError
  protected realtime remote_patience = HANDSHAKE_TIMEOUT * CLOCK_PERIOD;

  `uvm_component_utils(rdi_overtaken_request_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    layer_upper_driver #(virtual rdi_if)::type_id::set_type_override(
        held_stall_driver::get_type());
    super.build_phase(phase);
    adapter_cfg.request_delay.set_range(0, USUAL_DELAY_MOST);
    adapter_cfg.acknowledge_delay.set_range(0, USUAL_DELAY_MOST);

    // Block responds late, as the Adapter delays it
    remote_cfg.local_may_be_late = 1;
    remote_cfg.request_timeout = remote_patience;
  endfunction

  protected virtual function void choose_timers();
    handshake_timeout = PATIENCE;
    adapter_cfg.linkerror_residency = $urandom_range(HANDSHAKE_TIMEOUT, 1);
  endfunction

  // PM request is refused long before the timeout
  protected virtual function void list_requests(
      ref sideband_msg_e requests[$]);
    requests = '{SidebandMsgLinkMgmtRdiReqActive, SidebandMsgLinkMgmtRdiReqRetrain,
                 SidebandMsgLinkMgmtRdiReqLinkReset, SidebandMsgLinkMgmtRdiReqDisable};
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    if (!$cast(driver, env.m_rdi_agent.driver)) `uvm_fatal("driver", "not replaced")
    env.training.has_own_events = 0;
  endfunction

  virtual task run_stimulus();
    fork
      remote.start(env.m_remote_agent.sequencer);
    join_none
    repeat (rounds) begin
      sideband_msg_e request = pick_request();
      use_short_stalls();
      ask_adapter_for(RequestActive);
      env.m_rdi_agent.link.wait_for_status(StatusActive);
      #($urandom_range(REST_MOST) * CLOCK_PERIOD);
      if (request == SidebandMsgLinkMgmtRdiReqActive) overtake_active();
      else overtake(request);

      // If a response was sent just before, RDI may be down for another reason
      wait (is_link_down(env.m_rdi_agent.link.status));
      check_next_link();
    end
    use_short_stalls();
    ask_adapter_for(RequestActive);
    env.m_rdi_agent.link.wait_for_status(StatusActive);
    #DRAIN_TIME;
  endtask

  protected function void use_short_stalls();
    driver.stall_delay.set_range(0, USUAL_DELAY_MOST);
  endfunction

  // Next link starts without open requests of the previous one
  protected virtual task check_next_link();
  endtask

  // Each request is used once before one is repeated
  local function sideband_msg_e pick_request();
    if (requests.size() == 0) begin
      list_requests(requests);
      requests.shuffle();
    end
    return requests.pop_front();
  endfunction

  local task overtake(sideband_msg_e request);
    int unsigned hold = (remote_patience + MESSAGE_TIME) / CLOCK_PERIOD +
                        OVERTAKEN_MOST;
    driver.stall_delay.set_range(hold, hold + HOLD_MORE);
    send_request(request);
    give_up();
  endtask

  // Remote is ready for Active and this Adapter still makes no request
  local task overtake_active();
    ask_adapter_for(RequestRetrain);
    ask_adapter_for(RequestNop);
    partner.wait_for_own_request(SidebandMsgLinkMgmtRdiReqActive);
    give_up();
  endtask

  local task give_up();
    #remote_patience;
    #($urandom_range(OVERTAKEN_MOST) * CLOCK_PERIOD);
    send_request(SidebandMsgLinkMgmtRdiReqLinkError);
  endtask

  protected task send_request(sideband_msg_e message);
    sideband_message_sequence request =
        sideband_message_sequence::type_id::create("request");
    request.message = message;
    request.waits_for_response = 0;

    // The open requests of the previous link ended with it
    env.m_remote_agent.sequencer.release_link_request(message);
    request.start(env.m_remote_agent.sequencer);
  endtask
endclass
