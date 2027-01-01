// Monitors the pins of FDI for a request that counts as a new one. This needs a
// clock without a request earlier during the same time in Reset
class new_request;
  bit asked;

  task watch(virtual fdi_if fdi_vif, fdi_state_e wanted);
    bit none;
    forever begin
      @(posedge fdi_vif.clock);
      if (fdi_vif.reset !== 1'b0 || fdi_vif.state_sts !== FdiStateReset) none = 0;
      else if (fdi_vif.state_req === FdiStateReset) none = 1;
      else if (fdi_vif.state_req === wanted && none) asked = 1;
    end
  endtask
endclass
