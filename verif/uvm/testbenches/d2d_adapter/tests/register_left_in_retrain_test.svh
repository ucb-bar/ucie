// Remote takes the link down while it trains, and FDI leaves a fixed number
// of clocks after RDI has returned slower or narrower than before
class register_left_in_retrain_test extends register_base_test;
  `uvm_component_utils(register_left_in_retrain_test)

  // Most clocks after which a degraded link still counts as a separate change
  localparam int unsigned GAP_MOST = 3;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    register_link_change_sequence stimulus =
        register_link_change_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    stimulus.only_leaves = 1;
    stimulus.aims = 1;
    stimulus.wanted_gap = $urandom_range(GAP_MOST);
    return stimulus;
  endfunction
endclass
