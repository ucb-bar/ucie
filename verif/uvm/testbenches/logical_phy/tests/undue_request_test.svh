// Remote sends a request of a later state in SBINIT, or one of PHYRETRAIN.
// The design sends no response, and the training continues.
// undue_message_checker checks both
class undue_request_test extends stray_wish_test;
  `uvm_component_utils(undue_request_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function training_state_e draw_state();
    return StateSbInit;
  endfunction

  protected virtual function sideband_msg_e draw_repair_request();
    case ($urandom_range(3))
      0: return SidebandMsgMbInitCalDoneReq;
      1: return SidebandMsgLfsrClearErrorReq;
      2: return SidebandMsgMbTrainRxClkCalStartReq;
      default: return SidebandMsgPhyRetrainRetrainStartReq;
    endcase
  endfunction
endclass
