// Random activity on all sides while software repeatedly writes the two timer
// registers. Longer times for a few clocks must have no effect
class rdi_changed_timers_test extends rdi_controller_test;
  localparam int unsigned LONGEST_TIME = 24'hFFFFFF;
  localparam int unsigned REST_CLOCKS = 400;
  localparam int unsigned CLOCKS_MOST = 20;

  `uvm_component_utils(rdi_changed_timers_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual task run_stimulus();
    fork
      change_timers();
    join_none
    super.run_stimulus();
  endtask

  local task change_timers();
    forever begin
      #($urandom_range(REST_CLOCKS) * CLOCK_PERIOD);
      env.training.lengthen_timers(
          $urandom_range(LONGEST_TIME, handshake_timeout),
          $urandom_range(LONGEST_TIME, adapter_cfg.linkerror_residency),
          $urandom_range(CLOCKS_MOST, 1));
    end
  endtask
endclass
