// Remote stops answering and returns no credit, while software continues
// its accesses. The link has to go down with the last timeout that software
// allows
class register_dead_remote_sequence extends register_base_sequence;
  localparam int unsigned ROUNDS = 2;
  localparam int unsigned DEAD_PERCENT = 100;
  localparam int unsigned PROTOCOL_ACCESSES = 4;

  // PHY may hold the first requests until their time ends
  localparam int unsigned KEPT_MOST = 3;

  // First ones may still have been answered
  localparam int unsigned ACCESSES_MORE = 2;
  localparam realtime LOGGING_TIME = 1us;

  // Set by the test
  int unsigned threshold;

  // Set as well if software enables an error pin for the timeout
  bit is_let_through;

  `uvm_object_utils(register_dead_remote_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    expect_reset_with("LinkStatusTimeoutLogged");
    repeat (ROUNDS) begin
      settle();
      if (is_let_through) let_timeout_through();
      ask_in_vain();
      #LOGGING_TIME;
      read_log();

      // Fatal error that stays enabled may keep the link down
      if (is_let_through) mask_all_errors();
    end
    settle();
  endtask

  local task let_timeout_through();
    word_t every_error = ALL_ERRORS;
    word_t severity = $urandom_range(1) ? ALL_ERRORS : 0;
    word_t mask = ALL_ERRORS & ~(1 << ADAPTER_TIMEOUT);
    access(1, model.uncorrectable_status.get_address(), every_error);
    access(1, model.uncorrectable_severity.get_address(), severity);
    access(1, model.uncorrectable_mask.get_address(), mask);
  endtask

  local task ask_in_vain();
    sideband_config remote = p_sequencer.remote_sequencer.cfg;
    int unsigned usual_silence = remote.silent_percent;
    int unsigned kept = $urandom_range(KEPT_MOST);
    remote.silent_percent = DEAD_PERCENT;
    remote.withholds_credits = 1;
    if (kept != 0) spend_credits();
    for (int unsigned i = 0; i < threshold + ACCESSES_MORE &&
         layer_types_pkg::is_active(p_sequencer.rdi_sequencer.link.status) &&
         !mailbox_is_stuck; i++)
      fork
        use_mailbox(1, 1);
        if (i + 1 == kept) let_go_at_timeout();
        access_over(p_sequencer.software_sequencer, PROTOCOL_ACCESSES, 1);
      join
    let_go();
    remote.withholds_credits = 0;
    remote.silent_percent = usual_silence;
  endtask

  // Request may be leaving as its time ends
  local task let_go_at_timeout();
    @triggered;
    wait_clocks($urandom_range(timeout_cycles + CLOCKS_AROUND,
                               timeout_cycles - CLOCKS_AROUND));
    let_go();
  endtask

  // Software clears the logs that it has read, so the next round is logged
  // again. The requests still have no answer then, but that is no new timeout
  local task read_log();
    word_t status, reason;
    if ($urandom_range(1)) reset_controller("LinkStatusTimeoutLogged");
    access(0, model.uncorrectable_status.get_address(), status);
    access(0, model.header_log_2.get_address(), reason);
    access(1, model.uncorrectable_status.get_address(), status);
    #LOGGING_TIME;
    access(0, model.uncorrectable_status.get_address(), status);
  endtask
endclass
