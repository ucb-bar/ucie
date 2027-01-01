// Remote always advertises parameters that can't resolve, and software
// reads how the registers report it
class register_failed_exchange_test extends register_status_test;
  `uvm_component_utils(register_failed_exchange_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function events_e pick_events();
    return EventsFailedExchange;
  endfunction
endclass
