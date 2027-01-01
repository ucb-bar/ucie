// Reports each change of the requested state and of the state itself
class fdi_monitor extends uvm_monitor;
  virtual fdi_if fdi_vif;

  uvm_analysis_port #(fdi_item) ap;
  fdi_state_e status = FdiStateReset;

  // Time of the last entry into each state, since a state can last only one
  // clock
  realtime    seen_at [fdi_state_e];

  // Request of the Protocol Layer in the last clock of each state
  fdi_state_e left_with [fdi_state_e];

  `uvm_component_utils(fdi_monitor)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap = new("ap", this);
  endfunction

  task run_phase(uvm_phase phase);
    logic [3:0] request, shown;
    fdi_item    item;
    forever begin
      @(negedge fdi_vif.clock);
      if (fdi_vif.reset !== 1'b0) continue;
      if (fdi_vif.state_req === request && fdi_vif.state_sts === shown) continue;

      // New request in the same state isn't a new entry
      if (fdi_vif.state_sts !== shown) begin
        left_with[status] = fdi_state_e'(request);
        seen_at[fdi_state_e'(fdi_vif.state_sts)] = $realtime;
      end
      request      = fdi_vif.state_req;
      shown        = fdi_vif.state_sts;
      status       = fdi_state_e'(shown);
      item         = fdi_item::type_id::create("item");
      item.request = fdi_state_e'(request);
      item.status  = status;
      `uvm_info("fdi_state", item.convert2string(), UVM_HIGH)
      ap.write(item);
    end
  endtask
endclass
