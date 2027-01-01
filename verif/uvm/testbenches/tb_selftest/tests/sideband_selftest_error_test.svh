// Sends the fault selected by +error, and checks that the monitor reports it.
// The left die is the remote, and the right one represents the design
class sideband_selftest_error_test extends sideband_selftest_random_test;
  `uvm_component_utils(sideband_selftest_error_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // Late response is a setting of the agent, and not a separate kind of
  // packet
  localparam string LATE_RESPONSE = "late_response";
  localparam string NO_RESPONSE = "no_response";
  localparam string SECOND_LINK_REQUEST = "exchange_error_second_link_request";
  localparam string LINKERROR_OVER_REQUEST = "exchange_error_link_error_over_request";
  localparam realtime SHORT_LIMIT = 1us;
  localparam realtime LONG_TIMEOUT = 8ms;
  localparam int unsigned LATE_ANSWER = 2000;

  // Rules that only restrict the packets of the design
  localparam string OF_DESIGN = "sideband_packet_message_data_legal";
  localparam string UNLISTED = "exchange_error_unlisted_";

  local string error_name;

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    env.compares_packets = 0;
  endfunction

  protected virtual function void configure();
    super.configure();
    void'($value$plusargs("error=%s", error_name));
    left_cfg.error_injection_enabled = 1;
    right_cfg.error_injection_enabled = 1;

    // Some faults consist of a reserved bit that is set
    left_cfg.sends_reserved_bits = 0;
    right_cfg.sends_reserved_bits = 0;
    left_cfg.checks_reserved_fields = 1;
    right_cfg.checks_reserved_fields = 1;
    if (error_name == LATE_RESPONSE) begin
      right_cfg.response_limit = SHORT_LIMIT;
      if (!leaves_fault_out)
        left_cfg.response_delay.set_range(LATE_ANSWER, LATE_ANSWER);
    end
    if (error_name == NO_RESPONSE) right_cfg.response_limit = SHORT_LIMIT;
    if (error_name == LINKERROR_OVER_REQUEST) begin
      left_cfg.request_timeout = LONG_TIMEOUT;
      right_cfg.request_timeout = LONG_TIMEOUT;
    end

    // First request has to be open when the second one is sent
    if (error_name inside {SECOND_LINK_REQUEST, LINKERROR_OVER_REQUEST})
      right_cfg.response_delay.set_range(LATE_ANSWER, LATE_ANSWER);
  endfunction

  local function bit is_of_design();
    return expected_id == OF_DESIGN ||
           uvm_is_match({UNLISTED, "*"}, error_name);
  endfunction

  virtual task run_stimulus();
    sideband_error_sequence fault =
        sideband_error_sequence::type_id::create("fault");
    sideband_register_sequence accesses =
        sideband_register_sequence::type_id::create("accesses");
    initialize_link();
    if (error_name == NO_RESPONSE) begin
      ask_twice();
      return;
    end
    start_remotes();
    if (error_name == LATE_RESPONSE) begin
      ask_for_trainerror();
      return;
    end
    if (!enum_from_id #(sideband_error_e)::find(
            error_name, fault.packet_error) &&
        !enum_from_id #(sideband_error_sequence::exchange_error_e)::find(error_name,
                                                                         fault.exchange_error))
      `uvm_fatal("error_name", {"unknown +error=", error_name})
    left_remote.answers_registers = 0;
    if (!accesses.randomize()) `uvm_fatal("randomize", "accesses")
    fork
      if (leaves_fault_out) accesses.wait_for_sequence_state(UVM_FINISHED);
      else fault.start(is_of_design() ? env.m_right_agent.sequencer
                                      : env.m_left_agent.sequencer);
      accesses.start(env.m_right_agent.sequencer);
    join_any
    #DRAIN_TIME;
  endtask

  // Link stays up, so the second request has to wait for the response to
  // the first one, and no other event may end that wait
  local task ask_twice();
    if (leaves_fault_out) start_remotes();
    repeat (2)
      fork
        ask_for_linkreset();
      join_none
    #DRAIN_TIME;
  endtask

  local task ask_for_linkreset();
    sideband_message_sequence request =
        sideband_message_sequence::type_id::create("request");
    request.message = SidebandMsgLinkMgmtRdiReqLinkReset;
    request.start(env.m_right_agent.sequencer);
  endtask

  local task ask_for_trainerror();
    sideband_message_sequence request =
        sideband_message_sequence::type_id::create("request");
    request.message = SidebandMsgTrainErrorEntryReq;
    request.start(env.m_right_agent.sequencer);
  endtask
endclass
