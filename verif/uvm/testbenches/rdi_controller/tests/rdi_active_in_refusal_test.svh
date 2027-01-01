// The remote requests Active while RDI is in PMNAK. A compliant remote rarely
// does this, as "Active.PMNAK is only a sub-state of Active" and needs no
// handshake to leave it. The stray request must get its response, RDI must not
// change its state for it, and the next real entry needs its own handshake,
// which the message checker verifies
class rdi_active_in_refusal_test extends rdi_controller_test;
  localparam int unsigned ROUNDS = 10;

  // Our Adapter stays in PMNAK for this time, so that the request arrives in
  // that state
  localparam int unsigned REFUSAL_LEAST = 1000;
  localparam int unsigned REFUSAL_MOST = 1500;

  // Limit from the Adapter's request to the response and to Active
  localparam realtime ANSWER_LIMIT = HANDSHAKE_TIMEOUT * CLOCK_PERIOD;

  // Longer than any delay in the block, so that a late state change is detected
  localparam int unsigned WATCHED_CLOCKS = 60;

  localparam string REMOTE_FAULT = "sideband_link_one_link_request_open";
  local expected_error_catcher remote_fault;

  `uvm_component_utils(rdi_active_in_refusal_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    adapter_cfg.refusal_delay.set_range(REFUSAL_LEAST, REFUSAL_MOST);
    remote_fault = expected_error_catcher::type_id::create("remote_fault");
    remote_fault.expected_id = REMOTE_FAULT;
    remote_fault.tolerated_ids = '{"sideband_link_response_has_request"};
    uvm_report_cb::add(null, remote_fault);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.training.has_own_events = 0;
  endfunction

  virtual task run_stimulus();
    mailbox #(sideband_packet) heard;
    situation_log::expect_one("active_requested_in_pmnak");
    situation_log::expect_one("entered_after_stray_answer");
    fork
      remote.start(env.m_remote_agent.sequencer);
    join_none
    ask_adapter_for(RequestActive);
    repeat (ROUNDS) begin
      env.m_rdi_agent.link.wait_for_status(StatusActive);
      fork
        ask_adapter_for($urandom_range(1) ? RequestL1 : RequestL2);
      join_none
      env.m_rdi_agent.link.wait_for_status(StatusActivePmnak);
      heard = env.m_remote_agent.sequencer.listen();
      ask_from_refusal();
      expect_answer(heard);
      enter_again();
    end
    env.m_rdi_agent.link.wait_for_status(StatusActive);
    #DRAIN_TIME;
  endtask

  local task enter_again();
    #($urandom_range(WATCHED_CLOCKS) * CLOCK_PERIOD);
    ask_adapter_for(RequestRetrain);
    situation_log::note("entered_after_stray_answer");
  endtask

  local task ask_from_refusal();
    sideband_message_sequence request =
        sideband_message_sequence::type_id::create("request");
    request.message = SidebandMsgLinkMgmtRdiReqActive;
    request.waits_for_response = 0;
    request.start(env.m_remote_agent.sequencer);
    if (env.m_rdi_agent.link.status == StatusActivePmnak)
      situation_log::note("active_requested_in_pmnak");
  endtask

  local task expect_answer(mailbox #(sideband_packet) heard);
    fork begin
      fork
        fork
          wait_for_answer(heard);
          watch_status();
        join
        begin
          wait (env.m_rdi_agent.link.request == RequestActive);
          #ANSWER_LIMIT;
          `uvm_error("active_not_answered", $sformatf(
              "expected Rsp.Active and Active within %0t of the request, %s",
              ANSWER_LIMIT,
              {"actual ", status_name(env.m_rdi_agent.link.status)}))
        end
      join_any
      disable fork;
    end join
  endtask

  local task wait_for_answer(mailbox #(sideband_packet) heard);
    sideband_packet packet;
    do heard.get(packet);
    while (packet.direction != SidebandDirectionToRemote ||
           packet.message != SidebandMsgLinkMgmtRdiRspActive);
  endtask

  // Expects PMNAK until our Adapter requests Active, and Active after that
  local task watch_status();
    layer_link_status link = env.m_rdi_agent.link;
    while (link.request != RequestActive) begin
      expect_status(StatusActivePmnak);
      #CLOCK_PERIOD;
    end
    link.wait_for_status(StatusActive);
    repeat (WATCHED_CLOCKS) begin
      expect_status(StatusActive);
      #CLOCK_PERIOD;
    end
  endtask

  local function void expect_status(state_status_e status);
    if (env.m_rdi_agent.link.status != status)
      `uvm_error("moved_by_stray_request", $sformatf(
          "expected %s, as only the local Adapter moves RDI here, actual %s",
          status_name(status), status_name(env.m_rdi_agent.link.status)))
  endfunction
endclass
