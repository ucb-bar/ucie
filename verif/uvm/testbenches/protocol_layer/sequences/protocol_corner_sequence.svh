// Creates situations that random traffic rarely reaches, in random order
class protocol_corner_sequence extends protocol_base_sequence;
  typedef enum int {
    CornerStallWithNewActive, CornerQuickRetrains, CornerLinkErrorInStall,
    CornerSimultaneousErrors, CornerIsolatedErrorPair, CornerTrainingErrorOnWord,
    CornerLinkErrorDuringExit, CornerConsecutiveStalls, CornerLinkErrorEndsUnrequested
  } corner_e;

  rand int unsigned rounds;
  constraint a_few_c { rounds inside {[8:16]}; }

  localparam int unsigned WORDS_MOST = 6;
  localparam int unsigned DISTANCE_MOST = 6;
  localparam int unsigned REPORTS = 8;
  localparam int unsigned RETRAINS = 8;
  localparam int unsigned REPEATS_MOST = 3;
  localparam int unsigned BAD_PERCENT = 50;
  localparam int unsigned LATE_WAKE_PERCENT = 30;
  localparam int unsigned REQUEST_AFTER_MOST = 8;
  localparam int unsigned QUICK_MOVE_MOST = 3;
  localparam int unsigned QUICK_ANSWER_MOST = 1;
  localparam int unsigned TRAINING_LEAST = 4;
  localparam int unsigned TRAINING_MOST = 12;

  // At this rate a word waits most of the time
  localparam int unsigned HARDLY_READY = 5;

  // At this rate a word often waits, but not for long
  localparam int unsigned SOMETIMES_READY = 40;
  localparam int unsigned LINKERROR_AFTER_MOST = 3;
  localparam int unsigned BEFORE_THE_END_MOST = 2;

  local bit is_finished;

  `uvm_object_utils(protocol_corner_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    layer_config adapter = p_sequencer.fdi_sequencer.cfg;
    layer_config usual;
    if (!$cast(usual, adapter.clone())) `uvm_fatal("clone", "adapter")
    set_enables('1);

    // Acknowledge may come long after the link is up
    adapter.withholds_wake = happens(LATE_WAKE_PERCENT);
    set_request(UserRequestActive, 1);
    if (adapter.withholds_wake && $urandom_range(1)) begin
      answer_wake_after_active();

      // Driver keeps a handle to this delay object, and copying the whole
      // configuration would replace it
      adapter.acknowledge_delay.copy(usual.acknowledge_delay);
      adapter.copy(usual);
    end
    fork
      while (!is_finished) send_words($urandom_range(WORDS_MOST, 1));
      begin
        repeat (rounds) begin
          wait_for_status(StatusActive);
          visit();
          adapter.copy(usual);
        end
        is_finished = 1;
      end
    join
    settle();
  endtask

  local task visit();
    corner_e corner;
    if (!std::randomize(corner)) `uvm_fatal("randomize", "corner")
    `uvm_info("corner", corner.name(), UVM_HIGH)
    case (corner)
      CornerStallWithNewActive: stall_with_new_active();
      CornerQuickRetrains: retrain_quickly();
      CornerLinkErrorInStall: enter_linkerror_in_stall();
      CornerSimultaneousErrors: show_errors_together();
      CornerIsolatedErrorPair: show_lone_error_pair();
      CornerTrainingErrorOnWord: show_training_error_on_word();
      CornerLinkErrorDuringExit: ask_for_linkerror_on_way_down();
      CornerConsecutiveStalls: stall_in_a_row();
      CornerLinkErrorEndsUnrequested: ask_as_linkerror_ends_itself();
      default: ;
    endcase
  endtask

  // The block requests the clock once after a reset and never releases it, so
  // the acknowledge has to wait for the intended state
  local task answer_wake_after_active();
    layer_config adapter = p_sequencer.fdi_sequencer.cfg;
    state_status_e place;
    randcase
      1: place = StatusRetrain;
      1: place = StatusLinkReset;
      1: place = StatusDisabled;
    endcase
    `uvm_info("corner", {"wake answered in ", place.name()}, UVM_HIGH)
    adapter.training_delay.set_range(TRAINING_LEAST, TRAINING_MOST);
    adapter.ends_itself_percent = 0;
    wait_for_status(StatusActive);

    // LinkReset and Disabled last until the user requests Active, while Retrain
    // ends soon
    if (place != StatusRetrain) set_request(UserRequestActive, 0);
    else adapter.acknowledge_delay.set_range(0, QUICK_ANSWER_MOST);
    command_adapter(place);
    wait_for_status(place);
    adapter.withholds_wake = 0;
    if (place != StatusRetrain) #(p_sequencer.cfg.patience());
    set_request(UserRequestActive, 1);
    wait_for_status(StatusActive);
  endtask

  // Word that waited at the end of Active is the first one of the next
  // Active
  local task stall_with_new_active();
    p_sequencer.fdi_sequencer.cfg.ready_percent = HARDLY_READY;
    #($urandom_range(DISTANCE_MOST) * 1ns);
    command_adapter($urandom_range(1) ? StatusLinkError : StatusRetrain);
    wait (!layer_types_pkg::is_active(p_sequencer.fdi_sequencer.link.status));
    wait_for_status(StatusActive);
    stall();
  endtask

  // All delays are short, so a slow transmitter still processes one change when
  // the next one arrives. A stall that ends before the change of state leaves
  // an offered word, and one that ends after it must not.
  local task retrain_quickly();
    layer_config adapter = p_sequencer.fdi_sequencer.cfg;
    adapter.ready_percent = HARDLY_READY;
    adapter.carry_on_percent = 0;
    adapter.transition_delay.set_range(0, 0);
    adapter.training_delay.set_range(0, 0);
    repeat (RETRAINS) begin
      adapter.early_release_percent = $urandom_range(1) ? 100 : 0;
      command_adapter(StatusRetrain);
      wait_for_status(StatusRetrain);
      wait_for_status(StatusActive);
      if ($urandom_range(1)) stall();
    end
  endtask

  // Each stall starts in the clock in which the previous one ends, with waiting
  // words. The last stall may lead to a change of state.
  local task stall_in_a_row();
    layer_config adapter = p_sequencer.fdi_sequencer.cfg;
    protocol_env_config cfg = p_sequencer.cfg;
    if (cfg.has_separate_clocks()) return;
    adapter.ready_percent = SOMETIMES_READY;
    adapter.transition_delay.set_range(0, QUICK_MOVE_MOST);
    adapter.carry_on_percent = 100;
    cfg.stalls_to_repeat = $urandom_range(REPEATS_MOST, 1);
    fork
      randcase
        1: stall();
        1: command_adapter(StatusRetrain);
        1: command_adapter(StatusLinkReset);
        1: command_adapter(StatusDisabled);
      endcase
      begin
        wait (cfg.stalls_to_repeat == 0 ||
              !layer_types_pkg::is_active(p_sequencer.fdi_sequencer.link.status));
        adapter.carry_on_percent = 0;
      end
    join
    cfg.stalls_to_repeat = 0;
  endtask

  // Adapter accepts the remaining offer, so the stall can be acknowledged.
  // A word may already be accepted in the first clock of LinkError, most likely
  // if the word waits until then.
  local task enter_linkerror_in_stall();
    layer_config adapter = p_sequencer.fdi_sequencer.cfg;
    bit waits_for_linkerror = $urandom_range(1);
    adapter.ready_percent = waits_for_linkerror ? HARDLY_READY
                                                : SOMETIMES_READY;
    if (waits_for_linkerror) adapter.transition_delay.set_range(0, 0);
    #($urandom_range(DISTANCE_MOST) * 1ns);
    fork
      stall();
      begin
        #($urandom_range(LINKERROR_AFTER_MOST) * 1ns);
        if (waits_for_linkerror) adapter.ready_percent = 100;
        command_adapter(StatusLinkError);
      end
    join
  endtask

  // Words without gaps, legal ones after corrupted ones, together with the
  // other error pins
  local task show_errors_together();
    report_enables_s settings[$];
    for (int i = 0; i < 2 ** $bits(report_enables_s); i++)
      settings.push_back(report_enables_s'(i));
    settings.shuffle();
    p_sequencer.fdi_sequencer.cfg.valid_percent = 100;
    foreach (settings[i]) begin
      set_enables(settings[i]);
      fork
        repeat (REPORTS) give_word(happens(BAD_PERCENT));
        repeat (REPORTS)
          randcase
            1: report_error(LayerReportedErrorNonfatal);
            1: report_error(LayerReportedErrorCorrectable);
            1: report_error(LayerReportedErrorCorrectableAndNonfatal);
          endcase
      join
    end
    set_enables('1);
  endtask

  // No error follows the second one, as its report could hide a missing report
  local task show_lone_error_pair();
    p_sequencer.fdi_sequencer.cfg.valid_percent = 100;
    give_word(1);
    repeat ($urandom_range(3, 1)) give_word(0);
    give_word(1);
    #(2 * p_sequencer.cfg.patience());
  endtask

  // Previous words may still be in progress
  local task show_training_error_on_word();
    p_sequencer.fdi_sequencer.cfg.valid_percent = 100;
    fork
      repeat (REPORTS) give_word(0);
      begin
        #($urandom_range(REPORTS) * 1ns);
        report_error(LayerReportedErrorTraining);
      end
    join
    wait_for_status(StatusLinkError);
  endtask

  // LinkError has a minimum duration, so a request at any other time would
  // arrive long before its end
  local task ask_as_linkerror_ends_itself();
    layer_config adapter = p_sequencer.fdi_sequencer.cfg;
    int unsigned clocks = adapter.linkerror_residency -
                          $urandom_range(BEFORE_THE_END_MOST);
    adapter.ends_itself_percent = 100;
    adapter.transition_delay.set_range(0, 0);
    set_request(UserRequestActive, 0);
    command_adapter(StatusLinkError);
    wait_for_status(StatusLinkError);
    #(clocks * p_sequencer.cfg.clock_period);
    set_request(UserRequestActive, 1);
  endtask

  // User may raise a higher request while the Adapter responds to the first
  // one
  local task ask_for_linkerror_on_way_down();
    layer_config adapter = p_sequencer.fdi_sequencer.cfg;
    user_request_e first = $urandom_range(1) ? UserRequestDisabled : UserRequestLinkReset;
    bit is_in_active;
    adapter.carry_on_percent = 0;
    adapter.transition_delay.set_range(0, QUICK_MOVE_MOST);
    adapter.training_delay.set_range(TRAINING_LEAST, TRAINING_MOST);
    randcase
      1: is_in_active = 1;
      1: begin
        command_adapter(StatusRetrain);
        wait_for_status(StatusRetrain);
      end
      1: begin
        first = UserRequestDisabled;
        set_request(UserRequestLinkReset, 1);
        wait_for_status(StatusLinkReset);
      end
    endcase
    set_request(first, 1);

    // In this case the stall starts first, and it takes long with a slow
    // transmitter
    if (is_in_active && $urandom_range(1))
      wait (p_sequencer.fdi_sequencer.link.is_leaving ||
            !layer_types_pkg::is_active(p_sequencer.fdi_sequencer.link.status));
    else #($urandom_range(REQUEST_AFTER_MOST) * 1ns);
    set_request(UserRequestLinkError, 1);
    for (int unsigned i = 0; i < REQUESTS; i++)
      if (i != UserRequestLinkError)
        set_request(user_request_e'(i), $urandom_range(1));
    wait_for_status(StatusLinkError);
    clear_requests();
    set_request(UserRequestActive, 1);
  endtask
endclass
