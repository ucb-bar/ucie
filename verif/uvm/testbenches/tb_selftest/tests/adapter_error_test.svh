// Runs the model of the Adapter with one fault, and creates the traffic that
// this fault needs. +error=NAME selects the fault, and +expect=ID names the
// rule that has to detect it
class adapter_error_test extends adapter_base_test;
  `uvm_component_utils(adapter_error_test)

  local adapter_fault_e fault;
  local faulty_adapter_model model;

  localparam int unsigned ROUNDS = 4;
  localparam int unsigned ROUNDS_MOST = 20;
  localparam int unsigned SLOW_ANSWER = 500;
  localparam int unsigned SLOW_REQUEST = 500;
  localparam int unsigned LONG_GAP = 200;
  localparam int unsigned LONGER_TIMEOUT = 4;
  localparam int unsigned SELDOM_VALID_PERCENT = 20;
  localparam bit [31:0] RESERVED_MOST = '1;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    string name;
    void'($value$plusargs("error=%s", name));
    if (!enum_from_id #(adapter_fault_e)::find(name, fault))
      `uvm_fatal("error_name", {"unknown +error=", name})
    uvm_config_db #(adapter_fault_e)::set(this, "env.model", "fault", fault);
    super.build_phase(phase);
    if (!leaves_fault_out)
      adapter_model::type_id::set_type_override(
          faulty_adapter_model::get_type());
  endfunction

  virtual function void end_of_elaboration_phase(uvm_phase phase);
    super.end_of_elaboration_phase(phase);
    if (!leaves_fault_out && !$cast(model, env.get_child("model")))
      `uvm_fatal("no_fault", "no faulty_adapter_model in the environment")
  endfunction

  // Remote may exceed its time limit only for the faults that need a
  // missing response
  protected virtual function void configure();
    super.configure();
    if (fault inside {AdapterFaultGivesUpExchangeEarly, AdapterFaultGivesUpExchangeLate,
                      AdapterFaultGivesUpWaitEarly, AdapterFaultGivesUpWaitLate,
                      AdapterFaultLeavesTimeoutByLinkReset} || is_of_open_request())
      cfg.m_remote_agent_cfg.remote_may_be_late = 1;
    case (fault)
      // Framing error only corrupts a word that is waiting
      AdapterFaultHidesBadWord: cfg.m_rdi_agent_cfg.valid_percent = SELDOM_VALID_PERCENT;
      AdapterFaultMissesLinkErrorPulse: cfg.m_fdi_agent_cfg.linkerror_pulse_percent = PERCENT;

      // Request of the Protocol Layer has to come after the exchange
      AdapterFaultRequestsActiveUnrequested:
        cfg.m_fdi_agent_cfg.request_delay.set_range(SLOW_REQUEST, SLOW_REQUEST);

      // Handshake has to end before RDI changes its state
      AdapterFaultEntersAsRdiLeaves: begin
        cfg.m_rdi_agent_cfg.early_release_percent = PERCENT;
        cfg.m_rdi_agent_cfg.early_release_gap.set_range(LONG_GAP, LONG_GAP);
      end

      // With this fault lp_irdy never rises without a word, so the PHY must not
      // wait for it
      AdapterFaultOffersWordInGap: cfg.m_rdi_agent_cfg.irdy_first_percent = 0;

      // Protocol Layer that sampled no exit has no new request, so the remote
      // has to start the next link
      AdapterFaultHidesRdiExit: begin
        cfg.m_rdi_agent_cfg.remote_starts_training = 1;
        cfg.m_rdi_agent_cfg.early_training_percent = 0;
      end

      // Words have to arrive while the remote delays its response to the exit
      // request
      AdapterFaultDropsWordsBeforeExit:
        cfg.m_remote_agent_cfg.response_delay.set_range(SLOW_ANSWER, SLOW_ANSWER);
      default: ;
    endcase
  endfunction

  // Faults that need an open request for Active while another event occurs
  // on the link
  local function bit is_of_open_request();
    return fault inside {
        [AdapterFaultForgetsQuestionInRetrain:AdapterFaultWaitsOnAfterAgreement]};
  endfunction

  // Several events have to fit into one timeout in this case
  protected virtual function int unsigned choose_timeout(
      int unsigned by_default);
    if (is_of_open_request()) return LONGER_TIMEOUT * by_default;
    return super.choose_timeout(by_default);
  endfunction

  // Fault without a moment gets many rounds, which would take too long on a
  // slow interface
  protected virtual function int unsigned slow_percent();
    return 0;
  endfunction

  // Detected fault ends the run. A fault without a moment gets more rounds
  virtual task run_stimulus();
    int unsigned rounds;
    start_remote();
    while (rounds < ROUNDS || !was_injected() && rounds < ROUNDS_MOST) begin
      run_sequence();
      rounds++;

      // No more words are transferred, and the checks at the end of the run
      // detect this
      if (fault == AdapterFaultKeepsFdiStalled && was_injected()) return;
    end
  endtask

  protected virtual function bit was_injected();
    return model == null || model.moments != 0;
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    if (fault == AdapterFaultMindsReservedBits)
      env.remote_adapter.partner.capabilities.reserved =
          $urandom_range(RESERVED_MOST, 1);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    if (is_of_open_request()) return create_open_request();
    case (fault)
      AdapterFaultReportsInvalidTwice, AdapterFaultKeepsFailedLink: return create_failure();
      AdapterFaultHidesFdiExit:
        return adapter_bring_up_sequence::type_id::create("stimulus");
      AdapterFaultOffersWordInGap, AdapterFaultKeepsFdiStalled:
        return adapter_lone_stall_sequence::type_id::create("stimulus");
      AdapterFaultEntersAsRdiLeaves:
        return adapter_early_release_sequence::type_id::create("stimulus");
      AdapterFaultHidesLocalExit: return create_local_exit();
      AdapterFaultLeavesInTraining:
        return adapter_held_exit_sequence::type_id::create("stimulus");
      AdapterFaultGivesUpExchangeEarly, AdapterFaultGivesUpExchangeLate:
        return create_timeout(SidebandMsgAdvCapAdapter);
      AdapterFaultGivesUpWaitEarly, AdapterFaultGivesUpWaitLate,
      AdapterFaultLeavesTimeoutByLinkReset:
        return create_timeout(SidebandMsgLinkMgmtAdapter0RspActive);
      AdapterFaultAgreesToSleep, AdapterFaultRefusesSleepEarly, AdapterFaultRefusesSleepLate:
        return create_request(adapter_requests_sequence::RequestRemotePowerManagement);
      AdapterFaultAgreesToParity, AdapterFaultIgnoresParity:
        return create_request(adapter_requests_sequence::RequestRemoteParityFeature);
      AdapterFaultHidesBadWord: return create_request(
          adapter_requests_sequence::RequestPhySpoilsWord);
      AdapterFaultIgnoresRetrain: return create_request(
          adapter_requests_sequence::RequestSoftwareRetrain);
      AdapterFaultMissesLinkErrorPulse: return create_request(
          adapter_requests_sequence::RequestProtocolRaisesLinkError);
      default: return adapter_random_sequence::type_id::create("stimulus");
    endcase
  endfunction

  local function adapter_base_sequence create_open_request();
    adapter_open_request_sequence stimulus;
    case (fault)
      AdapterFaultForgetsQuestionInRetrain: stimulus =
          create_entry(adapter_retrained_entry_sequence::EntryRequestedBefore);
      AdapterFaultForgetsAnswerInRetrain: stimulus =
          create_entry(adapter_retrained_entry_sequence::EntryAnsweredBefore);
      AdapterFaultRequestsAgainAfterRetrain, AdapterFaultCountsOldAnswer: stimulus =
          create_entry(adapter_retrained_entry_sequence::EntryAnsweredLate);
      AdapterFaultWaitsAnewInRetrain: stimulus =
          create_entry(adapter_retrained_entry_sequence::EntryNeverAnswered);
      AdapterFaultRequestsBehindOpenRequest:
        stimulus = adapter_shared_code_sequence::type_id::create("stimulus");
      AdapterFaultForgetsSeenDisabled: stimulus =
          adapter_withdrawn_disable_sequence::type_id::create("stimulus");
      AdapterFaultForgetsRemoteDisabled: stimulus =
          adapter_late_disable_sequence::type_id::create("stimulus");
      AdapterFaultForgetsRemoteLinkReset: stimulus =
          adapter_lost_exit_sequence::type_id::create("stimulus");
      default:
        stimulus = adapter_slow_receiver_sequence::type_id::create("stimulus");
    endcase
    stimulus.timeout_cycles = timeout_cycles;
    stimulus.clock_period = cfg.clock_period;
    stimulus.clock_reset_vif = clock_reset_vif;
    return stimulus;
  endfunction

  local function adapter_open_request_sequence create_entry(
      adapter_retrained_entry_sequence::entry_e row);
    adapter_retrained_entry_sequence stimulus =
        adapter_retrained_entry_sequence::type_id::create("stimulus");
    stimulus.link_checker = env.link_checker;
    stimulus.only_row = row;
    stimulus.has_only_row = 1;
    return stimulus;
  endfunction

  local function adapter_base_sequence create_local_exit();
    adapter_local_exit_sequence stimulus =
        adapter_local_exit_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    cfg.m_rdi_agent_cfg.holds_start = 1;
    return stimulus;
  endfunction

  local function adapter_base_sequence create_failure();
    adapter_failed_exchange_sequence stimulus =
        adapter_failed_exchange_sequence::type_id::create("stimulus");
    stimulus.registers = env.m_adapter_register_agent.driver;
    return stimulus;
  endfunction

  local function adapter_base_sequence create_timeout(
      sideband_msg_e missing);
    adapter_timeout_sequence stimulus =
        adapter_timeout_sequence::type_id::create("stimulus");
    stimulus.timeout = cfg.exchange_timeout;
    stimulus.clock_period = cfg.clock_period;
    stimulus.missing = missing;
    stimulus.missing.rand_mode(0);
    return stimulus;
  endfunction

  local function adapter_base_sequence create_request(
      adapter_requests_sequence::request_e request);
    adapter_requests_sequence stimulus =
        adapter_requests_sequence::type_id::create("stimulus");
    stimulus.request = request;
    stimulus.request.rand_mode(0);
    return stimulus;
  endfunction
endclass
