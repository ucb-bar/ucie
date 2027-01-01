// Remote responds with a MsgInfo that the tables of the spec don't list.
// This doesn't count as a response, so the time must continue until the correct
// response arrives or the time limit is reached
class rdi_undefined_answer_test extends rdi_silent_remote_test;
  // This is an error of the remote, which its own monitor reports
  local expected_error_catcher remote_fault;

  localparam string REMOTE_FAULT = "sideband_packet_message_info_legal";
  localparam bit [15:0] REGULAR = 0;
  localparam int unsigned ANSWERS_MOST = 3;

  `uvm_component_utils(rdi_undefined_answer_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    remote_fault = expected_error_catcher::type_id::create("remote_fault");
    remote_fault.expected_id = REMOTE_FAULT;
    uvm_report_cb::add(null, remote_fault);
  endfunction

  protected virtual task react(sideband_msg_e request);
    realtime asked_at = $realtime;
    int unsigned count = $urandom_range(ANSWERS_MOST, 1);
    repeat (count) begin
      #($urandom_range(handshake_timeout / (2 * ANSWERS_MOST)) * CLOCK_PERIOD);
      answer_wrongly(request);
    end
    if ($urandom_range(1)) expect_failure(request, asked_at);
    end_silence();
  endtask

  // Often one bit away from the two defined values
  local task answer_wrongly(sideband_msg_e request);
    sideband_message_sequence response =
        sideband_message_sequence::type_id::create("response");
    bit [15:0] info;
    do
      randcase
        1: info = $urandom;
        1: info = 1 << $urandom_range($bits(info) - 1);
        1: info = ~(1 << $urandom_range($bits(info) - 1));
      endcase
    while (info inside {REGULAR, MESSAGE_STALL});
    response.message = answer_to(request);
    response.message_info = info;
    `uvm_info("undefined_answer", $sformatf("%s with 0x%0h",
                                            response.message.name(), info),
              UVM_LOW)
    response.start(env.m_remote_agent.sequencer);
  endtask

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    if (!remote_fault.caught.is_on())
      `uvm_error("not_caught", {"expected ", REMOTE_FAULT, ", actual none"})
  endfunction
endclass
