// Software lets RDI leave LinkError after a time that may be shorter than the
// entry into TRAINERROR. The Adapter requests Active at once, and the old link
// must not come up again
class rdi_short_linkerror_test extends rdi_controller_test;
  localparam int unsigned REQUEST_MOST = 5;

  `uvm_component_utils(rdi_short_linkerror_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    adapter_cfg.request_delay.set_range(0, REQUEST_MOST);
  endfunction

  protected virtual function void choose_timers();
    super.choose_timers();
    adapter_cfg.linkerror_residency = $urandom_range(HANDSHAKE_TIMEOUT, 1);
  endfunction
endclass
