// Requests states in place of the Protocol Layer, and releases the pins when
// the sequence ends its request
class fdi_driver extends uvm_driver #(fdi_item);
  virtual fdi_if fdi_vif;

  `uvm_component_utils(fdi_driver)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  task run_phase(uvm_phase phase);
    forever begin
      seq_item_port.get_next_item(req);
      ask(req);
      seq_item_port.item_done();
    end
  endtask

  // Request without an expected answer returns the pins to the Protocol Layer
  local task ask(fdi_item item);
    realtime start = $realtime;
    @(negedge fdi_vif.clock);
    fdi_vif.wanted = item.request;
    fdi_vif.asking = item.answers.size() > 0;
    if (!fdi_vif.asking) return;
    do @(negedge fdi_vif.clock);
    while (!(fdi_state_e'(fdi_vif.state_sts) inside {item.answers}) &&
           $realtime - start < item.limit);
    item.status   = fdi_state_e'(fdi_vif.state_sts);
    item.answered = item.status inside {item.answers};
    item.took     = $realtime - start;
  endtask
endclass
