// Sideband and the mainband initialization with a remote that responds
// without delay, up to the first step of the training
class initialization_test extends logical_phy_base_test;
  localparam int unsigned STATE_TIMEOUT = 48000;

  `uvm_component_utils(initialization_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void adjust_config();
    cfg.state_timeout = STATE_TIMEOUT;
    cfg.maximum_rate = DataRate4Gt;
    cfg.requests_quarter_rate = 0;
    cfg.is_x8 = 0;
    cfg.remote.be_quickest();
    cfg.post_randomize();
  endfunction

  virtual task run_stimulus();
    env.judging.has_link = 0;
    testbench_clock_vif.apply_reset();
    start_training();
    wait (env.remote.status.state == StateMbTrainValVref);
  endtask
endclass
