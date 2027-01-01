// Random activity on all sides, and the remote sets the reserved bits of every
// packet. A request whose MsgInfo has the value of a Stall must still get its
// response
class rdi_reserved_info_test extends rdi_controller_test;
  `uvm_component_utils(rdi_reserved_info_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    remote_cfg.sends_reserved_bits = 1;
  endfunction
endclass
