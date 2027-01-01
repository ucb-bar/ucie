// Remote sends a TX adjust request without a pending recalibration, in any
// state of a training. The spec requires a response to a received request but
// doesn't cover this case, so both one response and no response are correct.
// adjustment_answer_checker checks this
class stray_wish_test extends message_fault_test;
  `uvm_component_utils(stray_wish_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    forbidden_percent = 0;
  endfunction

  protected virtual function message_fault_e draw_fault(training_state_e state);
    return MessageFaultOutOfOrder;
  endfunction

  // LINKINIT has no separate position for an unexpected message
  protected virtual function training_state_e draw_state();
    training_state_e states[$];
    foreach (spoiler.messages_in[state])
      if (state != StateLinkInit) states.push_back(state);
    return states[$urandom_range(states.size() - 1)];
  endfunction

  protected virtual function void arm_fault(message_fault_e fault,
                                            training_state_e state);
    spoiler.injected_message = draw_repair_request();
    super.arm_fault(fault, state);
  endfunction

  protected virtual function sideband_msg_e draw_repair_request();
    return SidebandMsgRecalTrackTxAdjustReq;
  endfunction
endclass
