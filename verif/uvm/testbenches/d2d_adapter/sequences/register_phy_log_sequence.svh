// PHY trains repeatedly and reports its errors. Software reads its status
// and its logs, and clears them while the PHY still shows the cause
class register_phy_log_sequence extends register_base_sequence;
  localparam int unsigned ROUNDS = 8;
  localparam int unsigned EVENTS_MOST = 3;
  localparam int unsigned LOOKS_MOST = 3;
  localparam int unsigned WAIT_MOST = 60;
  localparam int unsigned CLEARS_PERCENT = 40;
  localparam int unsigned RELEASE_PERCENT = 50;
  localparam int unsigned FATAL_CLOCKS_MOST = 300;

  // Longer than the checker waits for a bit
  localparam int unsigned SETTLED_CLOCKS = 2 * PHY_LOG_CLOCKS;

  localparam int unsigned CLOCKS_IN_RESET = 400;

  // Set by the test
  virtual training_state_if training_state_vif;
  virtual phy_fault_if phy_fault_vif;

  `uvm_object_utils(register_phy_log_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  static function void expect_each();
    situation_log::expect_one("status_read_in_controller_reset");
  endfunction

  virtual task body();
    repeat (ROUNDS) begin
      settle();
      look();
      report();
      randcase
        2: take_link_down();
        2: command_phy(StatusRetrain);
        1: ;
      endcase

      // In the middle of a training as well
      look();
      report();
    end
    settle();
    clear_each_cause();
    reset_controller_alone();
    look();
  endtask

  // Advertisement of the remote stays valid until the next exchange
  local task reset_controller_alone();
    take_link_down();
    training_state_vif.remote_shows_both = 1;
    settle();
    training_state_vif.remote_shows_both = 0;
    look();
    fork
      clock_reset_vif.apply_controller_reset(CLOCKS_IN_RESET);
      begin
        wait_clocks(SETTLED_CLOCKS);
        situation_log::note("status_read_in_controller_reset");
        look();
      end
    join
    settle();
    look();
  endtask

  local task report();
    repeat ($urandom_range(EVENTS_MOST)) begin
      phy_cause_e cause;
      if (!std::randomize(cause)) `uvm_fatal("randomize", "event of the PHY")
      raise(cause);
      look();
      if (happens(RELEASE_PERCENT)) release_fatal();
    end
  endtask

  // Flags stay high as they do in the PHY, so only the event is new when
  // the same error occurs again
  local task clear_each_cause();
    phy_cause_e causes[$];
    phy_cause_e cause = cause.first();
    repeat (cause.num()) begin
      causes.push_back(cause);
      cause = cause.next();
    end
    causes.shuffle();
    foreach (causes[i]) begin
      repeat (2) begin
        raise(causes[i]);
        wait_clocks(SETTLED_CLOCKS);
        read_errors();
        clear_errors('1);
        repeat (2) begin
          wait_clocks(SETTLED_CLOCKS);
          read_errors();
        end
      end
    end
    release_fatal();
    wait_clocks(SETTLED_CLOCKS);
    read_errors();
  endtask

  local task raise(phy_cause_e cause);
    `uvm_info("phy_cause", cause.name(), UVM_LOW)

    // Fatal error has to fall before it can occur again
    if (cause inside {PhyCauseFatalTimeout, PhyCauseTimeoutWithRetry, PhyCauseFatalError})
      release_fatal();
    case (cause)
      PhyCauseFatalTimeout:
        training_state_vif.time_out($urandom_range($urandom_range(1) ? FATAL_CLOCKS_MOST
                                                           : 3));
      PhyCauseTimeoutWithRetry:
        training_state_vif.time_out_and_retry($urandom_range(FATAL_CLOCKS_MOST, 1));
      PhyCauseFatalError:       training_state_vif.fail_without_timeout();
      PhyCauseHandshakeTimeout: training_state_vif.pulse(training_state_vif.handshake_times_out);
      PhyCauseRemoteRequest:    training_state_vif.pulse(training_state_vif.remote_wants_error);
      default:                  raise_sideband_fault(cause);
    endcase
  endtask

  // One event, and a flag that stays high
  local task raise_sideband_fault(phy_cause_e cause);
    sideband_fault_e fault =
        sideband_fault_e'(cause - FIRST_SIDEBAND_CAUSE);
    fork
      phy_fault_vif.raise(fault);
      training_state_vif.pulse(training_state_vif.sideband_has_fault);
    join
  endtask

  local task release_fatal();
    if (training_state_vif.training_is_fatal) training_state_vif.end_fatal_error();
  endtask

  local task read_errors();
    word_t data;
    access(0, model.phy_log_1.get_address(), data);
  endtask

  local task clear_errors(word_t data);
    access(1, model.phy_log_1.get_address(), data);
  endtask

  // Checker compares each read
  local task look();
    repeat ($urandom_range(LOOKS_MOST, 1)) begin
      word_t data;
      wait_clocks($urandom_range(WAIT_MOST));
      access(0, model.phy_status.get_address(), data);
      access(0, model.phy_log_0.get_address(), data);
      read_errors();
      if (happens(CLEARS_PERCENT)) clear_errors($urandom());
    end
  endtask
endclass
