// After power up the PHY is controlled by its own test logic and accepts no
// word of the controller. Software hands it over before it starts the training,
// or some time into RESET with the training already requested. The link then
// has to come up as usual, and from MBINIT on the PHY has to accept each word
class phy_handover_test extends retrain_test;
  localparam int unsigned WAIT_NS_MOST = 2000;
  localparam logic [3:0] RESET_CODE = 0;

  `uvm_component_utils(phy_handover_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void end_of_elaboration_phase(uvm_phase phase);
    super.end_of_elaboration_phase(phase);
    control_vif.phy_is_local = 0;
  endfunction

  virtual task run_stimulus();
    bit is_requested_before = $get_initial_random_seed() % 2;
    realtime reset_time = cfg.reset_minimum() *
                          logical_phy_config::CLOCK_PERIOD;
    realtime wait_time = is_requested_before ?
        reset_time * $urandom_range(PERCENT - 1) / PERCENT :
        $urandom_range(WAIT_NS_MOST) * 1ns;
    testbench_clock_vif.apply_reset();
    if (is_requested_before) start_training();
    #(wait_time);
    if (control_vif.link_state !== RESET_CODE)
      `uvm_error("handover_in_reset", "expected RESET until the PHY belongs to the controller")
    @(control_vif.cb);
    control_vif.phy_is_local = 1;
    `uvm_info("handover", $sformatf("%0t after the reset, training %s",
        wait_time, is_requested_before ? "asked for" : "still to come"), UVM_LOW)
    if (!is_requested_before) start_training();
    bring_up_link();
    exchange_data();
    fork
      send_both_ways();
      retrain();
    join
    wait_for_arrival();
  endtask
endclass
