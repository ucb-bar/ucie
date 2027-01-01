// Every other link is lost again before RDI reaches Active, after a training
// from Reset and in a Retrain
class adapter_failed_training_test extends adapter_random_test;
  localparam int unsigned OFTEN = 50;

  `uvm_component_utils(adapter_failed_training_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function int unsigned lost_link_percent();
    return OFTEN;
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_failed_training_sequence stimulus =
        adapter_failed_training_sequence::type_id::create("stimulus");
    stimulus.phy_pins = env.phy_pins;
    return stimulus;
  endfunction

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    if (env.phy_pins.links_lost_in_reset == 0 ||
        env.phy_pins.links_lost_in_retrain == 0)
      `uvm_error("failed_training", $sformatf(
          "%s, actual %0d in Reset and %0d in Retrain",
          "expected links lost in both", env.phy_pins.links_lost_in_reset,
          env.phy_pins.links_lost_in_retrain))
  endfunction
endclass
