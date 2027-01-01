// Software reads the status registers while the link comes up, fails and is
// taken down
class register_status_test extends register_base_test;
  typedef enum int {EventsAnyTraffic, EventsRequests, EventsFailedExchange,
                EventsMissingAnswer} events_e;
  protected events_e events;

  // Both are short, and the settings of software for the error are random in
  // each round
  localparam int unsigned FAILURES = 4;
  localparam int unsigned SLOW_EXIT = 200;

  `uvm_component_utils(register_status_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function events_e pick_events();
    events_e picked;
    if (!std::randomize(picked)) `uvm_fatal("randomize", "events")
    return picked;
  endfunction

  protected virtual function void configure();
    super.configure();
    events = pick_events();
    `uvm_info("events", events.name(), UVM_LOW)

    // Remote breaks this rule on purpose
    if (events == EventsMissingAnswer) cfg.m_remote_agent_cfg.remote_may_be_late = 1;

    // Time for software to read the failure before RDI goes down
    if (events == EventsFailedExchange)
      cfg.m_rdi_agent_cfg.transition_delay.set_range(0, SLOW_EXIT);
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    register_status_sequence stimulus =
        register_status_sequence::type_id::create("stimulus");
    stimulus.events = create_events();
    if (events inside {EventsFailedExchange, EventsMissingAnswer})
      stimulus.rounds = FAILURES;
    stimulus.watches_exchange = events == EventsFailedExchange;
    stimulus.reports_errors = !has_late_messages();
    return stimulus;
  endfunction

  local function adapter_base_sequence create_events();
    adapter_failed_exchange_sequence failure;
    adapter_timeout_sequence missing;
    adapter_base_sequence other;
    case (events)
      EventsFailedExchange: begin
        failure = adapter_failed_exchange_sequence::type_id::create("events");
        failure.registers = env.m_adapter_register_agent.driver;
        other = failure;
      end
      EventsMissingAnswer: begin
        missing = adapter_timeout_sequence::type_id::create("events");
        missing.timeout = cfg.exchange_timeout;
        missing.clock_period = cfg.clock_period;
        other = missing;
      end
      EventsRequests: other = adapter_requests_sequence::type_id::create("events");
      default:        other = adapter_random_sequence::type_id::create("events");
    endcase
    if (!other.randomize()) `uvm_fatal("randomize", "events")
    return other;
  endfunction
endclass
