// Settings of an RDI or FDI agent
class layer_config extends uvm_object;
  uvm_active_passive_enum is_active = UVM_ACTIVE;
  layer_role_e            role = LayerRoleUpper;
  bit                     has_checks = 1;
  bit                     has_coverage = 1;
  bit                     error_injection_enabled = 0;

  // Set if each data direction has its own clock. Rules on the order of two
  // pins with different clocks are then disabled.
  bit                     has_separate_clocks = 0;

  // Cleared for a design without these pins, as a rule on a missing pin proves
  // nothing
  bit                     has_retimer_pins = 1;

  // Flit consists of flit_beats transfers of data_bytes
  int unsigned            data_bytes = 64;
  int unsigned            flit_beats = 1;
  int unsigned            config_width = 32;

  // Number of packets that each side can accept before it returns a credit
  int unsigned            upper_config_credits = 4;
  int unsigned            lower_config_credits = 4;
  sideband_location_e     config_location = SidebandLocationRdi;

  // Delays in clocks
  random_delay            acknowledge_delay;
  random_delay            transition_delay;
  random_delay            request_delay;

  // From Active.PMNAK to the request for Active, for which the spec has no
  // limit
  random_delay            refusal_delay;
  random_delay            gap_delay;
  random_delay            training_delay;

  // Longest time of pl_phyinrecenter in a Retrain
  int unsigned            recenter_clocks_most = 30;

  // From the end of the stall handshake to the change of state, or to the next
  // pl_trdy if the state doesn't change
  random_delay            early_release_gap;

  // From an abandoned state change to the next attempt to leave Active
  random_delay            carry_on_time;

  // For a layer that forwards the data of another layer, so no data may be lost
  // while the link is up. All data is sent before a receiver closes, and a Flit
  // that was not accepted before a Retrain is offered again.
  bit                     loses_no_data = 0;

  // For separate clocks, the data may follow the previous state for one round
  // trip if the design guarantees that. This is the number of clock edges for
  // one direction. 0 means a single synchronizer.
  int unsigned            crossing_edges = 0;

  int unsigned            ready_percent = 70;
  int unsigned            valid_percent = 70;

  // How often lp_linkerror is a pulse instead of a level until LinkError
  int unsigned            linkerror_pulse_percent = 0;

  // With this bit set, a request for LinkReset or Disabled stays asserted in
  // LinkError. That request can't end LinkError, so only an internal event of
  // the Lower Layer does.
  bit                     asks_down_in_linkerror;

  // With this bit set, a pulse in a state with a gated clock waits for the wake
  // handshake. Otherwise lp_linkerror is a level.
  bit                     wakes_partner_for_pulse;

  // How often pl_stallreq is deasserted before the state changes instead of
  // after it. The Lower Layer may do either.
  int unsigned            early_release_percent = 50;

  // How often a stall ends without a change of state, which then needs another
  // stall
  int unsigned            carry_on_percent = 30;

  // How often pl_trdy waits for lp_irdy after such a stall
  int unsigned            irdy_first_percent = 50;

  // How often pl_trdy is asserted for a single clock after such a stall and
  // then waits for a word. "No assumption should be made by Adapter about when
  // pl_trdy can de-assert or for how many cycles it remains de-asserted"
  int unsigned            ready_once_percent = 0;

  // How often that single clock comes while lp_stallack is still asserted
  int unsigned            early_ready_percent = 0;

  // Maximum number of data clocks for which pl_trdy stays asserted after
  // lp_stallack rises
  int unsigned            ready_after_stallack_most = 0;

  // How often the Upper Layer asserts lp_irdy without lp_valid after a stall,
  // until pl_trdy shows that the state doesn't change
  int unsigned            irdy_after_stall_percent = 50;

  // Set for a Lower Layer that keeps pl_trdy low after a stall until lp_irdy is
  // asserted, even with a separate data clock. The spec permits this. The
  // Adapter needs more from the PHY.
  bit                     waits_for_hint = 0;

  // Probability in each clock that this side breaks the stall handshake, to
  // test the reaction of the other side. An Upper Layer deasserts lp_stallack
  // while pl_stallreq is asserted. A Lower Layer deasserts pl_stallreq before
  // the acknowledge.
  int unsigned            breaks_stall_percent = 0;

  // Set by a test to keep the Lower Layer in a stall
  bit                     holds_stall = 0;

  // Lower Layer may start new Flits during a stall until it is ready to
  // change the state
  bit                     sends_in_stall = 0;

  // Spec has no time limit for the data that has to be accepted during a
  // stall. This limit is much longer than any pause of pl_trdy.
  int unsigned            stall_accept_clocks = 500;

  // Layer without a link discards its pending messages. Otherwise they would
  // be sent late.
  bit                     drops_old_messages = 0;

  // Set by a test to make the Lower Layer withhold credits
  bit                     withholds_credits = 0;

  // How often a Lower Layer starts training while the state is still LinkReset
  // or Disabled, as the remote may start the training
  int unsigned            early_training_percent = 0;

  // The Lower Layer reports an error by "a pulse of one or more cycles". These
  // are the limits of that length in clocks.
  int unsigned            error_pulse_most = 60;
  int unsigned            error_pulse_least = 1;

  // Framing error is also "a pulse of one or more cycles". Its length is up
  // to this many data clocks, or in some cases until the state leaves Active.
  int unsigned            framing_error_most = 1;
  int unsigned            framing_error_to_end_percent = 0;

  // How often a clock with a framing error has valid data
  int unsigned            framing_error_words_percent = 50;

  // How often a Lower Layer that is requested to enter LinkReset or Disabled
  // during training finishes the training first, so that it can inform the
  // remote
  int unsigned            exit_after_training_percent = 0;

  // How often a Lower Layer moves from LinkReset to Reset without a request for
  // Active, as after an internal reset
  int unsigned            linkreset_ends_itself_percent = 0;

  // The same for every state with the link down, including LinkReset. LinkError
  // still lasts its minimum time and as long as lp_linkerror is asserted.
  int unsigned            ends_itself_percent = 0;

  // With this bit set, the Lower Layer may enter Active without a request if it
  // continues to LinkReset or Disabled, as "The lower layer is permitted to
  // transition through Active"
  bit                     may_pass_active = 0;

  // With this bit cleared, a stall in LinkError violates a rule for the Adapter
  // and the RDI controller of this design. The spec leaves this to the Lower
  // Layer with "If the lower layer decides to perform a" stall.
  bit                     may_stall_in_linkerror = 0;

  // How often a Lower Layer stalls in LinkError to drain offered data
  int unsigned            stall_in_linkerror_percent = 0;

  // How often an Adapter whose clock keeps running requests Active in the first
  // Reset before the link is present. A change from NOP to Active starts a
  // training there.
  int unsigned            first_request_percent = 0;

  // How often a word or lp_irdy that was asserted at the start of LinkError
  // stays asserted, and the maximum time in clocks. The hold may continue into
  // the following Reset. The Upper Layer has to clean up its data path then,
  // and the spec names no time.
  int unsigned            holds_word_percent = 0;
  int unsigned            word_hold_most = 40;

  // How often an acknowledged stall ends in the same clock as the change of
  // state instead of later
  int unsigned            stall_ends_with_state_percent = 25;

  // How often a level for the start of a link is asserted before the clock is
  // requested, as "It is permitted for pl_inband_pres to assert before OR after
  // pl_clk_req asserts"
  int unsigned            level_before_clock_percent = 25;

  // For a model of a design that raises lp_linkerror without waiting for a
  // state
  bit                     raises_error_at_once = 0;

  // For a model of an Adapter whose responses can't wait. A message needs
  // pl_wake_ack first, and RDI may be down by then. "Permitted to keep
  // lp_wake_req asserted through states where clock gating is not permitted".
  bit                     keeps_clock_when_up = 0;

  // Set by a test to keep the Protocol Layer's receiver closed or open,
  // regardless of the Adapter's request
  bit                     keeps_receiver_shut = 0;
  bit                     keeps_receiver_open = 0;

  // How often the Adapter opens a receiver again in the same clock in which it
  // samples the receiver as closed
  int unsigned            reopens_at_once_percent = 25;

  // How often a request for LinkReset or Disabled is accepted in its first
  // clock, regardless of what the Upper Layer requests until the state has
  // changed
  int unsigned            keeps_first_request_percent = 50;

  // Set by a test to keep the Lower Layer from starting a training
  bit                     holds_start = 0;

  // Set by a test to make the remote start a new training after the link went
  // down, without a request from the Upper Layer
  bit                     remote_starts_training = 0;

  // Set by a test to keep the Lower Layer in training
  bit                     holds_training = 0;

  // Set by a test to make a training in Reset end without a link once the Upper
  // Layer has sampled the training
  bit                     fails_training = 0;

  // Set by a test to end the link while the state is still Active.
  // pl_inband_pres stays asserted "until Physical Layer determines the Link is
  // down".
  bit                     loses_presence = 0;

  // How often a link is lost before it reaches Active, after it became present
  // in Reset or while it is in Retrain. The training has failed.
  int unsigned            presence_lost_in_reset_percent = 0;
  int unsigned            presence_lost_in_retrain_percent = 0;

  // RDI stays in Retrain for up to this many clocks after such a loss. The
  // sideband still works, so queued messages of the remote may arrive or not.
  // The percentage applies only if old messages are discarded at all.
  int unsigned            lost_retrain_most = 10;
  int unsigned            delivers_in_lost_retrain_percent = 50;

  // How often a training that ends as the state goes down is still visible for
  // up to three clocks. This is not a link.
  int unsigned            late_presence_percent = 0;

  // Set by a test to keep the Lower Layer from acknowledging a new wake request
  bit                     withholds_wake = 0;

  // Active side deliberately sends requests that violate the packet rules,
  // so these rules are disabled for them
  bit                     sends_broken_requests = 0;

  // Active side sends packets that the receiver has to drop, with a wrong
  // parity or a message without a destination. They have a separate analysis
  // port.
  bit                     sends_spoiled_packets = 0;

  // Active side sends completions with unused destinations. The receiver
  // has to accept them by their tag.
  bit                     sends_any_destination = 0;

  // Agent sets the reserved bits of its packets at random, which the
  // receiver has to ignore. Without the check, reserved bits of both sides are
  // ignored.
  bit                     sends_reserved_bits = 0;
  bit                     checks_reserved_fields = 1;

  // Layer without clock gating may tie its clock request high
  bit                     holds_clock_request = 0;

  // Times from the spec in clocks. A test may shorten the LinkError time.
  int unsigned            clocks_per_microsecond = 1000;
  int unsigned            linkerror_residency = 16_000_000;

  // Minimum time a Lower Layer needs in LinkReset and Disabled to take a
  // link down before it can enter Reset
  realtime                link_down_time = 0;

  // How long lp_irdy may stay asserted after LinkError. The spec allows "a few
  // clocks" without a number, so this limit belongs to the testbench.
  int unsigned            data_clocks_after_linkerror = 8;

  // PHY may train to any speed and width. An Adapter has to show those of its
  // PHY, which the owner of the model writes to speed.
  bit                     follows_speed = 0;
  link_speed_s            speed = '0;

  // Target Link Speed, if software can set one
  bit [2:0]               fastest_speed = 3'b101;

  localparam int unsigned SLOWEST_PERCENT = 10;

  // A higher percentage would keep a Lower Layer in Active almost forever
  localparam int unsigned CARRIES_ON_MOST = 80;

  `uvm_object_utils_begin(layer_config)
    `uvm_field_enum(uvm_active_passive_enum, is_active, UVM_DEFAULT)
    `uvm_field_enum(layer_role_e, role, UVM_DEFAULT)
    `uvm_field_int(has_checks, UVM_DEFAULT)
    `uvm_field_int(has_coverage, UVM_DEFAULT)
    `uvm_field_int(error_injection_enabled, UVM_DEFAULT)
    `uvm_field_int(has_separate_clocks, UVM_DEFAULT)
    `uvm_field_int(has_retimer_pins, UVM_DEFAULT)
    `uvm_field_int(data_bytes, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(flit_beats, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(config_width, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(upper_config_credits, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(lower_config_credits, UVM_DEFAULT | UVM_DEC)
    `uvm_field_enum(sideband_location_e, config_location, UVM_DEFAULT)
    `uvm_field_object(acknowledge_delay, UVM_DEFAULT)
    `uvm_field_object(transition_delay, UVM_DEFAULT)
    `uvm_field_object(request_delay, UVM_DEFAULT)
    `uvm_field_object(refusal_delay, UVM_DEFAULT)
    `uvm_field_object(gap_delay, UVM_DEFAULT)
    `uvm_field_object(training_delay, UVM_DEFAULT)
    `uvm_field_object(early_release_gap, UVM_DEFAULT)
    `uvm_field_object(carry_on_time, UVM_DEFAULT)
    `uvm_field_int(loses_no_data, UVM_DEFAULT)
    `uvm_field_int(crossing_edges, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(recenter_clocks_most, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(ready_percent, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(valid_percent, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(linkerror_pulse_percent, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(asks_down_in_linkerror, UVM_DEFAULT)
    `uvm_field_int(wakes_partner_for_pulse, UVM_DEFAULT)
    `uvm_field_int(early_release_percent, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(carry_on_percent, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(irdy_first_percent, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(irdy_after_stall_percent, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(waits_for_hint, UVM_DEFAULT)
    `uvm_field_int(ready_once_percent, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(early_ready_percent, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(ready_after_stallack_most, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(breaks_stall_percent, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(sends_in_stall, UVM_DEFAULT)
    `uvm_field_int(drops_old_messages, UVM_DEFAULT)
    `uvm_field_int(withholds_credits, UVM_DEFAULT)
    `uvm_field_int(withholds_wake, UVM_DEFAULT)
    `uvm_field_int(early_training_percent, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(raises_error_at_once, UVM_DEFAULT)
    `uvm_field_int(keeps_clock_when_up, UVM_DEFAULT)
    `uvm_field_int(error_pulse_most, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(error_pulse_least, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(exit_after_training_percent, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(linkreset_ends_itself_percent, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(ends_itself_percent, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(may_stall_in_linkerror, UVM_DEFAULT)
    `uvm_field_int(stall_in_linkerror_percent, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(first_request_percent, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(holds_word_percent, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(word_hold_most, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(may_pass_active, UVM_DEFAULT)
    `uvm_field_int(level_before_clock_percent, UVM_DEFAULT)
    `uvm_field_int(stall_ends_with_state_percent, UVM_DEFAULT)
    `uvm_field_int(reopens_at_once_percent, UVM_DEFAULT)
    `uvm_field_int(keeps_first_request_percent, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(holds_start, UVM_DEFAULT)
    `uvm_field_int(remote_starts_training, UVM_DEFAULT)
    `uvm_field_int(holds_training, UVM_DEFAULT)
    `uvm_field_int(fails_training, UVM_DEFAULT)
    `uvm_field_int(loses_presence, UVM_DEFAULT)
    `uvm_field_int(lost_retrain_most, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(delivers_in_lost_retrain_percent, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(sends_broken_requests, UVM_DEFAULT)
    `uvm_field_int(sends_spoiled_packets, UVM_DEFAULT)
    `uvm_field_int(sends_any_destination, UVM_DEFAULT)
    `uvm_field_int(sends_reserved_bits, UVM_DEFAULT)
    `uvm_field_int(checks_reserved_fields, UVM_DEFAULT)
    `uvm_field_int(holds_clock_request, UVM_DEFAULT)
    `uvm_field_int(clocks_per_microsecond, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(linkerror_residency, UVM_DEFAULT | UVM_DEC)
    `uvm_field_real(link_down_time, UVM_DEFAULT)
    `uvm_field_int(data_clocks_after_linkerror, UVM_DEFAULT | UVM_DEC)
    `uvm_field_int(follows_speed, UVM_DEFAULT)
    `uvm_field_int(speed, UVM_DEFAULT)
    `uvm_field_int(fastest_speed, UVM_DEFAULT)
  `uvm_object_utils_end

  function new(string name = "");
    super.new(name);
    acknowledge_delay = random_delay::type_id::create("acknowledge_delay");
    transition_delay = random_delay::type_id::create("transition_delay");
    request_delay = random_delay::type_id::create("request_delay");
    refusal_delay = random_delay::type_id::create("refusal_delay");
    gap_delay = random_delay::type_id::create("gap_delay");
    training_delay = random_delay::type_id::create("training_delay");
    early_release_gap = random_delay::type_id::create("early_release_gap");
    carry_on_time = random_delay::type_id::create("carry_on_time");
    acknowledge_delay.set_range(0, 10);
    transition_delay.set_range(0, 40);
    request_delay.set_range(0, 20);
    refusal_delay.set_range(0, 20);
    gap_delay.set_range(0, 20);
    training_delay.set_range(10, 200);
    early_release_gap.set_range(0, 40);
    carry_on_time.set_range(0, 200);
  endfunction

  // Spec leaves all of these to the implementation
  virtual function void vary_habits(bit may_be_slow = 1);
    acknowledge_delay.vary(may_be_slow);
    transition_delay.vary(may_be_slow);
    request_delay.vary(may_be_slow);
    refusal_delay.vary(may_be_slow);
    gap_delay.vary(may_be_slow);
    training_delay.vary(may_be_slow);
    early_release_gap.vary(may_be_slow);
    carry_on_time.vary(may_be_slow);
    ready_percent = $urandom_range(100, SLOWEST_PERCENT);
    valid_percent = $urandom_range(100, SLOWEST_PERCENT);
    early_release_percent = $urandom_range(100);
    carry_on_percent = $urandom_range(CARRIES_ON_MOST);
    irdy_first_percent = $urandom_range(100);
    irdy_after_stall_percent = $urandom_range(100);
    keeps_first_request_percent = $urandom_range(100);
  endfunction

  function int unsigned flit_bytes();
    return data_bytes * flit_beats;
  endfunction
endclass
