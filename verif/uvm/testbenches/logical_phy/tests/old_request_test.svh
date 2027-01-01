// Request of the remote for LinkReset or Disabled arrives when the design
// leaves the old link, in the single cycle in which RDI is in Reset and the
// LTSM isn't in RESET yet. The local Adapter then delays lp_clk_ack for longer
// than the LTSM has to stay in RESET, which the spec allows, and a new training
// is requested. The old request must not take RDI down in that training.
//
// Remote has a fault here, because it sends while it has to hold its
// sideband low. The pins don't show the cycle in which the PHY accepts a
// request, so its last bit shifts by one cycle from link to link
class old_request_test extends link_up_test;
  localparam realtime FailedLaneClock = logical_phy_config::CLOCK_PERIOD;

  // Far more cycles than a PHY needs to accept a message
  localparam int unsigned CLOCKS_BEFORE = 24;
  localparam realtime LENGTH = 80ns;

  // Sufficient for the handshake into TRAINERROR, and short to limit the
  // duration of each link
  localparam int unsigned LINKERROR_CLOCKS = 2000;
  localparam realtime REST = 1us;

  local exit_watch watch;
  local bit is_disabled;
  local int unsigned followed;

  // Longer than the LTSM stays in RESET, and up to the end of a training
  localparam int unsigned HELD_NS_LEAST = 1000;
  localparam int unsigned HELD_NS_MOST = 40000;
  local slow_stall_driver driver;

  `uvm_component_utils(old_request_test)

  covergroup exits with function sample(bit is_disabled, bit is_followed);
    option.per_instance = 1;
    option.comment = "RDI-SM-01, a request that comes as RDI leaves LinkError";
    requested_rates: coverpoint is_disabled;
    taken: coverpoint is_followed;
    both: cross requested_rates, taken;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    exits = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.may_fail_trainings = 1;
    cfg.remote.starts_training = 0;
  endfunction

  virtual function void build_phase(uvm_phase phase);
    rdi_adapter_driver::type_id::set_inst_override(
        slow_stall_driver::get_type(), "env.adapter.driver", this);
    super.build_phase(phase);
    watch = exit_watch::type_id::create("watch", this);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.adapter.event_port.connect(watch.event_imp);
    env.sideband.packet_port.connect(watch.packet_imp);
    if (!$cast(driver, env.adapter.driver))
      `uvm_fatal("driver_state", "the local Adapter has a different driver")
  endfunction

  virtual task run_stimulus();
    is_disabled = $get_initial_random_seed() % 2;
    super.run_stimulus();
    write_timers(control_vif.state_timeout, control_vif.handshake_timeout,
                 control_vif.reset_minimum, LINKERROR_CLOCKS);
    for (int unsigned i = 0; i <= CLOCKS_BEFORE; i++) meet_exit(i);
    `uvm_info("stale_reqs", $sformatf("RDI followed %0d of %0d", followed,
                                        CLOCKS_BEFORE + 1), UVM_LOW)
    exchange_data();
  endtask

  // Last bit arrives CLOCKS_BEFORE cycles before RDI leaves LinkError,
  // minus the number of the round
  local task meet_exit(int unsigned turn);
    state_status_e wanted = is_disabled ? StatusDisabled : StatusLinkReset;
    bit is_followed;
    env.remote.hold_in_reset(1);
    fork
      take_link_down();
    join_none
    wait (rdi_vif.pl_state_sts === StatusLinkError);
    #((LINKERROR_CLOCKS - CLOCKS_BEFORE + turn) * FailedLaneClock - LENGTH);
    watch.start_over();
    fork
      env.remote.messages.send(is_disabled ? SidebandMsgLinkMgmtRdiReqDisable :
                                             SidebandMsgLinkMgmtRdiReqLinkReset);
      begin
        int unsigned held = control_vif.reset_minimum +
            $urandom_range(HELD_NS_MOST, HELD_NS_LEAST) * 1ns / FailedLaneClock;
        wait (rdi_vif.pl_state_sts !== StatusLinkError);
        driver.clock_delay.set_range(held, held);
      end
    join
    #(REST);
    env.remote.hold_in_reset(0);
    start_training();
    fork
      bring_up_link();
      begin
        @(posedge rdi_vif.lp_clk_ack);
        driver.answer_as_usual();
      end
    join
    is_followed = watch.has_shown_state(wanted);
    followed += is_followed;
    exits.sample(is_disabled, is_followed);
  endtask
endclass
