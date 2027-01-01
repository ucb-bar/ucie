// Messages that enable or disable a rule of this testbench arrive with
// wrong parity in Active. None of them may affect how the design's next actions
// are checked
class broken_start_test extends broken_header_test;
  `uvm_component_utils(broken_start_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function bit is_corrupted_in_this_state(sideband_msg_e message);
    return message inside {
        SidebandMsgMbTrainRxClkCalStartReq, SidebandMsgRecalTrackPatternInitReq,
        SidebandMsgMbTrainLinkSpeedExitToSpeedDegradeReq,
        SidebandMsgMbTrainLinkSpeedExitToSpeedDegradeResp};
  endfunction
endclass
