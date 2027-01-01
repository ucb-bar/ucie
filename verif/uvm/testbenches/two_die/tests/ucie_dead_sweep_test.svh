// Cuts the Valid wire of die A during the clock search, which has to report
// that no phase passes. The search has to end in SEARCH_EMPTY for die A, so the
// run itself can't pass.
class ucie_dead_sweep_test extends ucie_link_test;
  `uvm_component_utils(ucie_dead_sweep_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_dead_sweep_vseq::get_type());
    if (cfg.clk_mode != ClkModeGated)
      `uvm_fatal("clock_mode_seen", "this test needs --clock gated")
  endfunction
endclass
