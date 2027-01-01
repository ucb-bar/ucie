// Requests one state from the Upper Layer's side
class layer_state_sequence extends layer_base_sequence;
  rand state_request_e goal;
  state_status_e final_status;
  bit takes_back;

  `uvm_object_utils(layer_state_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    request_state(goal, final_status, takes_back);
  endtask
endclass
