// Error messages of the remote only arrive after the link has gone down.
// The status registers still have to show all of them
class register_late_error_test extends register_status_test;
  `uvm_component_utils(register_late_error_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function bit has_late_messages();
    return 1;
  endfunction

  protected virtual function events_e pick_events();
    return EventsAnyTraffic;
  endfunction

  protected virtual function sideband_msg_e pick_late_message();
    randcase
      1: return SidebandMsgErrMsgCorrectable;
      1: return SidebandMsgErrMsgNonFatal;
      1: return SidebandMsgErrMsgFatal;
    endcase
  endfunction
endclass
