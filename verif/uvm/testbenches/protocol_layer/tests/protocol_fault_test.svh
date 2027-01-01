// Applies one fault to the design's pins. +error=NAME selects the fault, and
// +expect=ID names the check that has to detect it.
class protocol_fault_test extends protocol_base_test;
  `uvm_component_utils(protocol_fault_test)

  // Some runs skip the first moments, so the fault occurs in more states of the
  // block. Few faults have that many moments in one run.
  localparam int unsigned FIRST_MOMENT_MOST = 8;
  localparam int unsigned SEEN_CLOCKS = 4;

  // The block requests the clock once after a reset, so the acknowledge has to
  // leave time for every possible first moment
  localparam int unsigned WAKE_ANSWER_LEAST = FIRST_MOMENT_MOST + 2;
  localparam int unsigned WAKE_ANSWER_MOST = 20;

  local bit resets_at_end;

  // With a clock that only runs when needed, an offer from Active remains
  localparam fault_e NEED_A_STOPPED_CLOCK[] = '{
      FaultOffersOneEdgeTooLong, FaultOffersAgainInReset,
      FaultOffersWithoutLinkError, FaultStopsClockInTraining,
      FaultShowsLinkBeforeClock};

  // In addition to the pauses that the design has to support
  localparam int unsigned PAUSE_LEAST = 9;
  localparam int unsigned PAUSE_MOST = 40;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    string name;
    super.build_phase(phase);
    void'($value$plusargs("error=%s", name));
    if (!enum_from_id #(fault_e)::find(name, fault))
      `uvm_fatal("error_name", {"unknown +error=", name})
    first_moment = $urandom_range(1) ? 1 : $urandom_range(FIRST_MOMENT_MOST, 1);

    // Control run, which shows that the check fails only because of the
    // fault
    resets_at_end = fault inside {FaultSleepsAfterReset, FaultStaysInReset};
    if (cfg.has_separate_clocks() && fault inside {NEED_A_STOPPED_CLOCK})
      stop_clock_for_fault();

    // This fault needs clock edges in LinkError
    if (cfg.has_separate_clocks() && fault == FaultOffersAgainInLinkError)
      park_transmit_clock(TransmitClockHabitPauses);
    quiet_clocks = int'(cfg.patience() / cfg.clock_period) + 1;
    bring_up_moments();
    if (leaves_fault_out) fault = FaultNone;
    if (fault == FaultSleepsAfterReset)
      protocol_word_scoreboard::type_id::set_type_override(
          sleeping_word_scoreboard::get_type());
  endfunction

  // Some moments are rare, and a run without one proves nothing
  local function void bring_up_moments();
    case (fault)
      FaultSendsWithdrawnWord: cfg.m_protocol_user_agent_cfg.flush_percent = 100;
      FaultForgetsUnrequestedReset: cfg.m_fdi_agent_cfg.ends_itself_percent = 100;
      FaultDropsWakeEarly:
        cfg.m_fdi_agent_cfg.acknowledge_delay.set_range(WAKE_ANSWER_LEAST,
                                            WAKE_ANSWER_MOST);
      FaultShowsWrongStatus: wrong_bit = $urandom_range(STATUS_BITS - 1);

      // These occur once or twice in a run
      FaultLeavesWordInReset, FaultRequestsOutOfReset, FaultRequestsAlone, FaultHidesRetrain,
      FaultEndsLinkErrorEarly, FaultRepeatsWordAfterLinkReset,
      FaultRepeatsWordAfterDisabled, FaultRepeatsWordAfterLinkError,
      FaultSendsOldWordAfterLinkReset, FaultSendsOldWordAfterDisabled,
      FaultSendsOldWordAfterLinkError, FaultForgetsPresence:
        first_moment = 1;
      default: ;
    endcase
  endfunction

  local function void stop_clock_for_fault();
    park_transmit_clock(TransmitClockHabitStops);
    stop_transmit_clock();
    if (leaves_fault_out) return;
    if (fault == FaultShowsLinkBeforeClock) begin
      first_moment = 1;
      forget_transmit_clock();
    end
    if (fault != FaultStopsClockInTraining) return;
    transmit_start.pauses = 1;
    transmit_start.pause = $urandom_range(PAUSE_MOST, PAUSE_LEAST) *
                           cfg.clock_period;
  endfunction

  // Adapter doesn't wait for a clock without an interface
  local function void forget_transmit_clock();
    virtual clock_start_if none;
    uvm_config_db #(virtual clock_start_if)::set(
        this, "*", "awaited_transmit_start", none);
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      if (fault == FaultShowsLinkBeforeClock) count_early_links();
    join_none
    super.run_phase(phase);
  endtask

  local task count_early_links();
    forever begin
      @(posedge transmit_start.clock_start_vif.is_over);
      if (!transmit_start.clock_start_vif.is_started) moments++;
    end
  endtask

  // Both faults only show at the end of a run with a second reset
  virtual task run_stimulus();
    super.run_stimulus();
    if (!resets_at_end) return;
    clock_reset_vif.apply_reset();
    if (fault == FaultStaysInReset) clock_reset_vif.reset <= 1;
    else super.run_stimulus();
    moments = first_moment;

    // Long enough for the monitor to sample the pins
    repeat (SEEN_CLOCKS) @(posedge clock_reset_vif.clock);
  endtask

  protected virtual function bit was_injected();
    return moments >= first_moment;
  endfunction

  protected virtual function protocol_base_sequence create_sequence();
    return protocol_fault_sequence::type_id::create("stimulus");
  endfunction
endclass
