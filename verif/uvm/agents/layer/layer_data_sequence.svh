// Burst of Flits from either layer
class layer_data_sequence extends layer_base_sequence;
  rand int unsigned flits;
  constraint short_burst_c { flits inside {[1:20]}; }

  // Flits discarded by a LinkError or a reset
  int unsigned lost;

  `uvm_object_utils(layer_data_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    layer_seq_item items[$];
    repeat (flits) begin
      layer_seq_item item;
      send_flit(item);
      items.push_back(item);
    end
    foreach (items[i]) begin
      items[i].wait_finished();
      lost += items[i].was_aborted;
    end
  endtask
endclass
