// Training stays in RESET for the full time that software may set. The
// other tests use a shorter time
class rdi_full_reset_test extends rdi_controller_test;
  localparam int unsigned RESET_CLOCKS = 1024;

  `uvm_component_utils(rdi_full_reset_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.training.reset_least = RESET_CLOCKS;
  endfunction

  virtual task run_stimulus();
    situation_log::expect_one("reset_for_full_time");
    super.run_stimulus();
  endtask
endclass
