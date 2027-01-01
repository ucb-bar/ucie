// Random traffic, while software repeatedly writes the timeout and the
// threshold of remote accesses. A longer timeout for a few clocks must not
// change anything
class adapter_changed_settings_test extends adapter_random_test;
  localparam int unsigned LONGEST_TIME = 24'hFFFFFF;
  localparam int unsigned REST_CLOCKS = 2000;
  localparam int unsigned CLOCKS_MOST = 20;

  `uvm_component_utils(adapter_changed_settings_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      change_settings(env.m_adapter_register_agent.driver);
    join_none
    super.run_phase(phase);
  endtask

  local task change_settings(adapter_register_driver registers);
    forever begin
      wait_clocks($urandom_range(REST_CLOCKS, 1));
      if (happens(HALF_THE_TIME)) begin
        registers.set_threshold($urandom());
        continue;
      end
      registers.set_timeout($urandom_range(LONGEST_TIME, timeout_cycles));
      wait_clocks($urandom_range(CLOCKS_MOST, 1));
      registers.set_timeout(timeout_cycles);
    end
  endtask

  local task wait_clocks(int unsigned clocks);
    #(clocks * cfg.clock_period);
  endtask
endclass
