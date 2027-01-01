// Local Adapter asserts lp_irdy after a stall before it has a word to send.
// "It is permitted to use lp_irdy as an early indication that the valid data
// will be resuming imminently". It stays asserted until pl_trdy
class early_ready_driver extends layer_upper_driver #(virtual rdi_if);
  bit waits_for_ready;
  int unsigned times_ready;
  int unsigned longest_wait;
  local int unsigned clocks_waited;

  `uvm_component_utils(early_ready_driver)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void step_data_engines();
    super.step_data_engines();
    if (now.lp_stallack) waits_for_ready = 1;
    if (!waits_for_ready || now.pl_state_sts !== StatusActive ||
        now.pl_stallreq !== 0 || now.lp_stallack || next.lp_valid ||
        next.lp_stallack) return;
    if (now.lp_irdy && now.pl_trdy === 1) begin
      waits_for_ready = 0;
      if (clocks_waited > longest_wait) longest_wait = clocks_waited;
      clocks_waited = 0;
      return;
    end
    if (!now.lp_irdy) times_ready++;
    next.lp_irdy = 1;
    clocks_waited++;
  endfunction
endclass

// Retrains, each with a preceding stall. After it the local Adapter asserts
// lp_irdy early and sends data later, and no data may be lost
class ready_after_stall_test extends retrain_test;
  local early_ready_driver driver;

  `uvm_component_utils(ready_after_stall_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    rdi_adapter_driver::type_id::set_inst_override(
        early_ready_driver::get_type(), "env.adapter.driver", this);
    super.build_phase(phase);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    if (!$cast(driver, env.adapter.driver))
      `uvm_fatal("driver_state", "the local Adapter has a different driver")
  endfunction

  virtual task run_stimulus();
    testbench_clock_vif.apply_reset();
    start_training();
    bring_up_link();
    repeat (RETRAINS) begin
      exchange_data();
      retrain();
      wait (!driver.waits_for_ready);
    end
    exchange_data();
  endtask

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    `uvm_info("ready_before_stall", $sformatf(
        "lp_irdy up %0d times without a word, for at most %0d clocks",
        driver.times_ready, driver.longest_wait), UVM_LOW)
    if (driver.times_ready < RETRAINS)
      `uvm_error("ready_before_stall", $sformatf(
          "expected lp_irdy without a word after each stall, actual %0d times",
          driver.times_ready))
  endfunction
endclass
