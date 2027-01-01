// Gives sequences access to the state of the link
class layer_sequencer extends uvm_sequencer #(layer_seq_item);
  layer_config cfg;
  layer_link_status link;

  `uvm_component_utils(layer_sequencer)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction
endclass
