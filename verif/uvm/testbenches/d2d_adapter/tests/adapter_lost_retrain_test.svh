// Messages of the remote arrive after a Retrain has lost the link
class adapter_lost_retrain_test extends adapter_open_request_test;
  `uvm_component_utils(adapter_lost_retrain_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_open_request_sequence create_steps();
    return adapter_lost_retrain_sequence::type_id::create("steps");
  endfunction
endclass
