// Random traffic with a PHY that stays in RESET for far less than the spec
// requires. This exceeds what the Adapter has to support
class adapter_short_reset_test extends adapter_random_test;
  `uvm_component_utils(adapter_short_reset_test)

  localparam int unsigned SHORT_LEAST = 200;
  localparam int unsigned SHORT_MOST = 600;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void set_training_delay(random_delay delay);
    delay.set_range(SHORT_LEAST, SHORT_MOST);
  endfunction
endclass
