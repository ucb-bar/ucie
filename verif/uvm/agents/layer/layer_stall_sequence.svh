// Stall of the Lower Layer without a change of state
class layer_stall_sequence extends layer_base_sequence;
  `uvm_object_utils(layer_stall_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    layer_seq_item item = make_item(LayerOperationStallOnly);
    give(item);
    item.wait_finished();
  endtask
endclass
