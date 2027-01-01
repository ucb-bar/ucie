// Forces the link to step down from one rate to a lower one, and checks traffic
// at the new rate. The result has to match a link that trains at that rate from
// reset.
class ucie_step_down_test extends ucie_link_test;
  localparam realtime TRAIN_LIMIT = 1500us;

  `uvm_component_utils(ucie_step_down_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    int gts;
    super.build_phase(phase);
    ucie_link_vseq::type_id::set_type_override(
      ucie_step_down_vseq::get_type());
    if (!$test$plusargs("TRAIN_LIMIT_US")) cfg.train_limit = TRAIN_LIMIT;
    if ($value$plusargs("STEP_DOWN_TO=%d", gts))
      cfg.step_down_to = rate_of(gts);
  endfunction
endclass
