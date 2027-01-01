// Messages arrive whose MsgInfo has a value that isn't in the tables, and one
// that returns no credit
class adapter_undefined_info_test extends adapter_undefined_message_test;
  `uvm_component_utils(adapter_undefined_info_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_undefined_message_sequence stimulus =
        adapter_undefined_message_sequence::type_id::create("stimulus");
    stimulus.only_info = 1;
    return stimulus;
  endfunction
endclass
