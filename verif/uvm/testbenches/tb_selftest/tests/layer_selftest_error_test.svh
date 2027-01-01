// Injects the fault selected by +error on one side, and checks that the monitor
// reports it
class layer_selftest_error_test
    #(type agent_t = int, type config_t = int) extends
    layer_selftest_test #(agent_t, config_t);
  local layer_error_e error;
  local bit by_lower;
  local bit has_struck;

  // Slow enough for the Lower Layer to change its state before the clock is
  // acknowledged
  localparam int unsigned SLOW_ACKNOWLEDGE = 30;
  localparam int unsigned SLOW_REQUEST = 500;
  localparam int unsigned SLOW_CREDIT = 500;
  localparam int unsigned ROUNDS = 10;
  localparam time FAULT_SPACING = 5us;
  localparam time END_SILENCE = 10us;

  `uvm_component_param_utils(layer_selftest_error_test #(agent_t, config_t))

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    env.compares_traffic = 0;
  endfunction

  protected virtual function void configure();
    string name;
    super.configure();
    void'($value$plusargs("error=%s", name));
    if (!enum_from_id #(layer_error_e)::find(name, error))
      `uvm_fatal("error_name", {"unknown +error=", name})
    by_lower = $test$plusargs("by_lower");
    upper_cfg.error_injection_enabled = !by_lower;
    lower_cfg.error_injection_enabled = by_lower;
    upper_cfg.holds_clock_request = 0;
    lower_cfg.holds_clock_request = 0;
    case (error)
      LayerErrorPresenceWithoutClock: begin
        upper_cfg.acknowledge_delay.set_range(SLOW_ACKNOWLEDGE,
                                              SLOW_ACKNOWLEDGE);
        upper_cfg.request_delay.set_range(0, 0);
      end

      // Otherwise the acknowledge could fall into the same clock as the request
      LayerErrorStallRequestTooEarly, LayerErrorReceiverRequestTooEarly:
        upper_cfg.acknowledge_delay.set_range(SLOW_ACKNOWLEDGE,
                                              SLOW_ACKNOWLEDGE);

      // Upper Layer must not request what the fault does without a request
      LayerErrorActiveUnrequested: begin
        upper_cfg.request_delay.set_range(SLOW_REQUEST, SLOW_REQUEST);
        lower_cfg.holds_clock_request = 1;
      end
      LayerErrorPmnakExitUnrequested:
        upper_cfg.refusal_delay.set_range(SLOW_ACKNOWLEDGE, SLOW_ACKNOWLEDGE);
      LayerErrorPmnakUnrequested, LayerErrorRetrainExitUnrequested:
        upper_cfg.request_delay.set_range(SLOW_ACKNOWLEDGE, SLOW_ACKNOWLEDGE);

      // Credits return too late for a sender that needs them
      LayerErrorConfigWithoutCredit:
        if (by_lower) upper_cfg.gap_delay.set_range(SLOW_CREDIT, SLOW_CREDIT);
        else lower_cfg.gap_delay.set_range(SLOW_CREDIT, SLOW_CREDIT);

      // Sender that has lost its only credit would wait forever
      LayerErrorConfigCreditNotReturned: begin
        upper_cfg.upper_config_credits = CONFIG_CREDITS_MOST;
        upper_cfg.lower_config_credits = CONFIG_CREDITS_MOST;
        lower_cfg.upper_config_credits = CONFIG_CREDITS_MOST;
        lower_cfg.lower_config_credits = CONFIG_CREDITS_MOST;
      end
      LayerErrorStallAcknowledgeInFlit: begin
        upper_cfg.flit_beats = FLIT_BEATS_MOST;
        lower_cfg.flit_beats = FLIT_BEATS_MOST;
      end

      // Each run tests one rule, and an early exit would violate the minimum
      // time in LinkError as well
      LayerErrorLinkErrorWithoutClock, LayerErrorLinkErrorLeftWhileRequested,
      LayerErrorLinkErrorLeftWithOpenReceiver:
        upper_cfg.linkerror_residency = 0;
      default: ;
    endcase
  endfunction

  virtual task run_stimulus();
    if (!leaves_fault_out)
      fork
        do begin
          inject_fault();
          #FAULT_SPACING;
        end while (error != LayerErrorConfigCreditNotReturned);
      join_none

    // Repeats until the fault has had an effect. The base test then ends the
    // run
    repeat (ROUNDS) super.run_stimulus();

    // Missing credit is only detected at the end
    if (error == LayerErrorConfigCreditNotReturned) #END_SILENCE;
  endtask

  // Some faults only violate the rule through the events after them, so a
  // single attempt may have no effect
  local task inject_fault();
    layer_error_sequence fault = layer_error_sequence::type_id::create("fault");
    fault.error = error;
    fault.start(by_lower ? env.m_lower_agent.sequencer : env.m_upper_agent.sequencer);
    has_struck = 1;
  endtask

  protected virtual function bit was_injected();
    return has_struck;
  endfunction
endclass
