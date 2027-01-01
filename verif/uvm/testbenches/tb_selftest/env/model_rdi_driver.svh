// Adapter on RDI for the model. A request for Active from the previous
// state would become a request to leave LinkError as soon as LinkError appears
// on RDI, although the Protocol Layer hasn't requested that yet. A new error of
// the Protocol Layer cancels its earlier request
class model_rdi_driver extends rdi_adapter_driver;
  local virtual fdi_if fdi_vif;

  `uvm_component_utils(model_rdi_driver)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual fdi_if)::get(this, "", "vif", fdi_vif))
      `uvm_fatal("no_interface", "no fdi_if named vif")
  endfunction

  // Model tracks the requests of the Protocol Layer, and gives permission
  // based on them
  protected virtual function bit may_ask_for_active();
    return 1;
  endfunction

  protected virtual function void step_engines();

    // Presence of the old link may remain visible for a few clocks after
    // RDI went down, and no response is required any more by then
    if (is_link_down(now.pl_state_sts) && now.pl_state_sts != StatusReset &&
        now.pl_inband_pres === 1)
      config_channel.drop_messages(now.pl_state_sts, 1);
    super.step_engines();
    if (last_status == StatusLinkError &&
        (clocks_in_status == 1 || fdi_vif.monitor_cb.pins.lp_linkerror !== 0))
      next.lp_state_req = RequestNop;
  endfunction
endclass
