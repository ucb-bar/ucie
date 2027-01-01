// Sequencer of a TileLink port. A device sequence reads the monitored requests
// from `request_fifo`
class tl_sequencer extends uvm_sequencer #(tl_seq_item);
  uvm_tlm_analysis_fifo #(tl_seq_item) request_fifo;

  `uvm_component_utils(tl_sequencer)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    request_fifo = new("request_fifo", this);
  endfunction
endclass
