// Moves the Lower Layer to a state without a request from the Upper Layer
class layer_command_sequence extends layer_base_sequence;
  rand state_status_e target;
  bit passes_active;

  `uvm_object_utils(layer_command_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    layer_seq_item item = make_item(LayerOperationEnterState);
    item.target = target;
    item.passes_active = passes_active;
    give(item);
  endtask
endclass
