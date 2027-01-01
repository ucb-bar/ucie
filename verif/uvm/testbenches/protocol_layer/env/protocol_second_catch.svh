// For a fault that several rules can detect first, depending on when it occurs.
// +or_expect=ID,ID lists the other rules, which also have to be tolerated
class protocol_second_catch extends uvm_report_catcher;
  string ids[$];
  uvm_event caught;

  `uvm_object_utils(protocol_second_catch)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual function action_e catch();
    if (get_severity() == UVM_ERROR && get_id() inside {ids}) caught.trigger();
    return THROW;
  endfunction
endclass
