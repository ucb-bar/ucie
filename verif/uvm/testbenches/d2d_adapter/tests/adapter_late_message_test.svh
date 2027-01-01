// PHY delivers messages of a link that went down, not only its register
// requests. Some are on the bus in the clock in which RDI enters Reset
class adapter_late_message_test extends adapter_random_test;
  `uvm_component_utils(adapter_late_message_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function bit has_late_messages();
    return 1;
  endfunction

  // +late_message=NAME limits a run to a single message
  protected virtual function sideband_msg_e pick_late_message();
    sideband_msg_e message = SidebandMsgUndefined;
    string name;
    if ($value$plusargs("late_message=%s", name) &&
        !enum_from_id #(sideband_msg_e)::find(name, message))
      `uvm_fatal("late_message", {"unknown message ", name})
    return message;
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_late_message_sequence steps;
    if (pick_late_message() != SidebandMsgUndefined)
      return super.create_sequence();
    steps = adapter_late_message_sequence::type_id::create("steps");
    steps.traffic = super.create_sequence();
    steps.clock_reset_vif = clock_reset_vif;
    steps.shows_scenes = 1;
    return steps;
  endfunction
endclass
