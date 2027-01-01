// Resets the design again in the middle of traffic
class adapter_reset_test extends adapter_random_test;
  localparam int unsigned RESETS = 4;
  localparam int unsigned SPACING_MOST = 5000;

  `uvm_component_utils(adapter_reset_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual task run_stimulus();
    fork
      super.run_stimulus();
      repeat (RESETS) begin
        #($urandom_range(SPACING_MOST) * 1ns);
        clock_reset_vif.apply_reset();
      end
    join
  endtask
endclass
