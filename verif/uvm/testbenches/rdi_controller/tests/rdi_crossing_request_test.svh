// Both dies request a state at the same time. The remote hasn't responded yet
// and sends its own request, which may arrive after the block has left the link
class rdi_crossing_request_test extends rdi_held_answer_test;
  localparam int unsigned DELAY_MOST = 6;
  localparam int unsigned FAILURE_PERCENT = 30;

  `uvm_component_utils(rdi_crossing_request_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    rounds = 16;
    situation_log::expect_one("requests_cross");
    situation_log::expect_one("request_after_failure");
  endfunction

  protected virtual task react(sideband_msg_e request);
    if (happens(FAILURE_PERCENT)) fail_link();
    wait_a_while();
    situation_log::note(env.m_rdi_agent.link.status == StatusLinkError
                            ? "request_after_failure" : "requests_cross");
    send_request(request == SidebandMsgLinkMgmtRdiReqActive);
    wait_a_while();
    partner.give_answers();
  endtask

  // Remote in Retrain can only request to leave the link
  local task send_request(bit is_in_retrain);
    sideband_message_sequence request =
        sideband_message_sequence::type_id::create("request");
    randcase
      2:                     request.message = SidebandMsgLinkMgmtRdiReqLinkReset;
      2:                     request.message = SidebandMsgLinkMgmtRdiReqDisable;
      2:                     request.message = SidebandMsgLinkMgmtRdiReqLinkError;
      is_in_retrain ? 0 : 2: request.message = SidebandMsgLinkMgmtRdiReqRetrain;
      is_in_retrain ? 0 : 1: request.message = SidebandMsgLinkMgmtRdiReqL1;
      is_in_retrain ? 0 : 1: request.message = SidebandMsgLinkMgmtRdiReqL2;
    endcase
    request.waits_for_response = 0;
    request.start(env.m_remote_agent.sequencer);
  endtask

  // From the same clock to more than the duration of a message
  local task wait_a_while();
    if ($urandom_range(1)) #($urandom_range(DELAY_MOST) * CLOCK_PERIOD);
    else #($urandom_range(CROSSING_TIME) * CLOCK_PERIOD);
  endtask
endclass
