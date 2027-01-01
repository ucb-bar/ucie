// In Active the remote sends an unrequested response that belongs to the end of
// a training or to one of its steps. After that the local Adapter ends the
// link. "The UCIe Module requesting exit to TRAINERROR must send {TRAINERROR
// Entry req} sideband message and wait for a response", so the unrequested
// response replaces neither the request nor the wait. In the second round the
// remote has lost its power by then, so the design's request gets no response
class stray_end_test extends link_up_test;
  localparam int unsigned SHORT_TIMEOUT = 24000;
  localparam int unsigned ROUNDS = 2;
  localparam int unsigned PAUSE_NS_LEAST = 200;
  localparam int unsigned PAUSE_NS_MOST = 2000;

  localparam sideband_msg_e STRAYS[] = '{
      SidebandMsgTrainErrorEntryResp, SidebandMsgMbTrainRepairEndResp,
      SidebandMsgMbTrainSpeedIdleDoneResp};

  `uvm_component_utils(stray_end_test)

  covergroup ends with function sample(sideband_msg_e unexpected_message,
                                       bit is_answered);
    option.per_instance = 1;
    option.comment = "TRAINERROR-01, an end after a stray response";
    ahead: coverpoint unexpected_message {
      bins unexpected_messages[] = {SidebandMsgTrainErrorEntryResp, SidebandMsgMbTrainRepairEndResp,
                       SidebandMsgMbTrainSpeedIdleDoneResp};
    }
    answered: coverpoint is_answered;
    both: cross ahead, answered;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ends = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.state_timeout = SHORT_TIMEOUT;
    cfg.may_fail_trainings = 1;
    cfg.sideband.error_injection_enabled = 1;
    cfg.post_randomize();
  endfunction

  virtual task run_stimulus();
    expected_fault_catcher::allow("sideband_link_response_has_request", "*");
    super.run_stimulus();
    for (int unsigned i = 0; i < ROUNDS * STRAYS.size(); i++)
      end_after_pattern(STRAYS[i % STRAYS.size()], i < STRAYS.size());
  endtask

  local task end_after_pattern(sideband_msg_e unexpected_message, bit is_answered);
    wait (env.remote.status.state == StateActive);
    env.remote.messages.send_unexpected_message(unexpected_message);
    #($urandom_range(PAUSE_NS_MOST, PAUSE_NS_LEAST) * 1ns);
    ends.sample(unexpected_message, is_answered);
    if (!is_answered) env.remote.power.cut_at_once();
    end_link();
    bring_up_link();
    exchange_data();
  endtask
endclass
