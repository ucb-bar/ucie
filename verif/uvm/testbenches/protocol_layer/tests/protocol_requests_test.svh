// Requests and changes of state so close together that they overlap in every
// phase
class protocol_requests_test extends protocol_random_test;
  localparam int unsigned SLEEP_MOST = 200;

  `uvm_component_utils(protocol_requests_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function protocol_base_sequence create_sequence();
    protocol_random_sequence stimulus =
        protocol_random_sequence::type_id::create("stimulus");
    stimulus.adapter_sleep_most = SLEEP_MOST;
    stimulus.user_sleep_most = SLEEP_MOST;
    return stimulus;
  endfunction
endclass
