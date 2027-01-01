// LinkError or a new link keeps the open requests of both dies open, which is
// the other possible reading of the spec. This test isn't part of the
// regression
class rdi_open_request_test extends rdi_controller_test;
  `uvm_component_utils(rdi_open_request_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    remote_cfg.link_loss_ends_requests = 0;
  endfunction
endclass
