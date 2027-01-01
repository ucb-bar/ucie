// Local Adapter still asserts lp_irdy when the link breaks during its data,
// through LinkError and for a few cycles of the following Reset. "Physical
// Layer must ignore lp_irdy when status is Reset", so none of the data may
// reach the remote, and the next link has to carry data as usual
class ready_in_linkerror_test extends link_up_test;
  localparam int unsigned EPISODES = 6;

  // In about half of the episodes data is offered when the link breaks
  localparam int unsigned EPISODES_MOST = 24;
  localparam int unsigned CLOCKS_MOST = 7;
  localparam int unsigned BURSTS_UNDER_WAY = 3;
  localparam int unsigned DATA_NS_MOST = 300;

  local eager_adapter_driver driver;

  `uvm_component_utils(ready_in_linkerror_test)

  covergroup endings with function sample(int unsigned clocks, bit was_held);
    option.per_instance = 1;
    option.comment = "clocks that lp_irdy stays up in Reset after LinkError";
    in_reset: coverpoint clocks iff (was_held) {
      bins counts[] = {[0:CLOCKS_MOST]};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    endings = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.may_fail_trainings = 1;
  endfunction

  virtual function void build_phase(uvm_phase phase);
    rdi_adapter_driver::type_id::set_inst_override(
        eager_adapter_driver::get_type(), "env.adapter.driver", this);

    // Shared rule requires lp_irdy low in LinkError as well. The spec
    // requires it only in Reset, and allows a few cycles there
    expected_fault_catcher::allow("rdi_layer_data_ends_with_active",
                               "*in StatusLinkError, actual 0b1 0b0");
    super.build_phase(phase);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    if (!$cast(driver, env.adapter.driver))
      `uvm_fatal("driver_state", "the local Adapter has a different driver")
    driver.keeps_ready = 1;
  endfunction

  virtual task run_stimulus();
    super.run_stimulus();
    for (int i = 0; i < EPISODES ||
                    driver.ready_held_count == 0 && i < EPISODES_MOST; i++) begin
      int unsigned previous_failed_lanes = driver.ready_held_count;
      driver.ready_clocks = $urandom_range(CLOCKS_MOST);
      break_under_data();

      // RDI returns to Reset only for the next link
      bring_up_link();
      endings.sample(driver.ready_clocks, driver.ready_held_count > previous_failed_lanes);
      exchange_data();
    end
    if (driver.ready_held_count == 0)
      `uvm_error("ready_unchanged", "expected lp_irdy up in LinkError, actual never")
  endtask

  // Data in transmission is lost with the link
  local task break_under_data();
    fork
      begin
        fork
          repeat (BURSTS_UNDER_WAY) begin
            rdi_data_sequence burst = rdi_data_sequence::type_id::create("b");
            if (!burst.randomize()) `uvm_fatal("randomize_failed", "burst")
            burst.start(env.adapter.sequencer);
          end
        join_none
        #($urandom_range(DATA_NS_MOST) * 1ns);
        take_link_down();
      end
    join
    wait (env.remote.status.state == StateReset);
    env.scoreboard.to_remote.forget();
    env.scoreboard.from_remote.forget();
  endtask

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("ready_unchanged", $sformatf("%0d times up into Reset",
                                      driver.ready_held_count), UVM_LOW)
  endfunction
endclass
