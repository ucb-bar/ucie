// Repeats the reset during traffic, and both sides start over. The reset may be
// shorter than one period of the data clocks
class layer_selftest_reset_test
    #(type agent_t = int, type config_t = int) extends
    layer_selftest_clocks_test #(agent_t, config_t);
  localparam int unsigned RESETS = 4;
  localparam int unsigned SPACING_MOST = 1500;
  localparam int unsigned RESET_CLOCKS_MOST = 12;

  `uvm_component_param_utils(layer_selftest_reset_test #(agent_t, config_t))

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function bit has_own_clocks();
    return $urandom_range(1);
  endfunction

  virtual task run_stimulus();
    fork
      super.run_stimulus();
      repeat (RESETS) begin
        #($urandom_range(SPACING_MOST) * 1ns);
        clock_reset_vif.apply_reset($urandom_range(RESET_CLOCKS_MOST, 1));
      end
    join

    // Reset ends every item, so some traffic has to follow the last one
    super.run_stimulus();
  endtask
endclass
