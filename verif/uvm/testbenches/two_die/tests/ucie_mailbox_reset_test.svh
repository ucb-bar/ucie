// Resets one controller while its remote waits for an answer, and checks that
// later accesses get their own answers
class ucie_mailbox_reset_test extends ucie_mailbox_test;
  // Time until a die stops waiting for a remote that is in reset, in cycles of
  // the 800 MHz clock
  localparam int unsigned SHORT_TIMEOUT = 4000;

  `uvm_component_utils(ucie_mailbox_reset_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_mailbox_reset_vseq::get_type());
    if (cfg.short_timeout == 0) cfg.short_timeout = SHORT_TIMEOUT;
  endfunction
endclass
