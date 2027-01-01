// Adapter on FDI for the model. It leaves LinkError when the model allows
// it, but the model sampled RDI one clock before. If RDI enters LinkError again
// in this clock, FDI has to stay there
class model_fdi_driver extends fdi_adapter_driver;
  local virtual rdi_if rdi_vif;

  `uvm_component_utils(model_fdi_driver)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual rdi_if)::get(this, "", "vif", rdi_vif))
      `uvm_fatal("no_interface", "no rdi_if named vif")
  endfunction

  protected virtual function void step_engines();
    if (next.pl_state_sts == StatusLinkError &&
        rdi_vif.monitor_cb.pins.pl_state_sts === StatusLinkError)
      permission.set_entry(StatusReset, 0);
    super.step_engines();
  endfunction
endclass
