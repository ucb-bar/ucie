// Software selects which errors are reported
class protocol_user_enable_sequence extends uvm_sequence #(protocol_user_item);
  rand report_enables_s enables;

  `uvm_object_utils(protocol_user_enable_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    protocol_user_item item = protocol_user_item::type_id::create("item");
    start_item(item);
    if (!item.randomize() with {operation == UserOperationSetEnables;
                                enables == local::enables;})
      `uvm_fatal("randomize", "enables")
    finish_item(item);
  endtask
endclass
