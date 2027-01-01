// PHY itself moves RDI out of LinkError after the minimum time. The Adapter
// requests nothing at that time, keeps its earlier request, or requests Active
// in the same clock. RDI must reach Reset within the time limit
class rdi_internal_reset_test extends rdi_controller_test;
  localparam int unsigned ROUNDS = 12;
  localparam int unsigned RESIDENCY_MOST = 200;

  // Adapter keeps its old request for longer than LinkError lasts
  localparam int unsigned LONG_DELAY = 4000;

  // Clocks before the reset at which the request may start
  localparam int unsigned CLOCKS_AHEAD = 10;

  // Time for a stall and the clock handshake
  localparam realtime FOLLOW_LIMIT = 2us;

  local int unsigned request_least;
  local int unsigned request_most;

  `uvm_component_utils(rdi_internal_reset_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.training.has_own_events = 0;
    request_least = adapter_cfg.request_delay.minimum;
    request_most = adapter_cfg.request_delay.maximum;
  endfunction

  protected virtual function void choose_timers();
    super.choose_timers();
    adapter_cfg.linkerror_residency = $urandom_range(RESIDENCY_MOST, 1);
  endfunction

  virtual task run_stimulus();
    fork
      remote.start(env.m_remote_agent.sequencer);
    join_none
    repeat (ROUNDS) begin
      adapter_cfg.request_delay.set_range(request_least, request_most);
      ask_adapter_for(RequestActive);
      env.m_rdi_agent.link.wait_for_status(StatusActive);
      randcase
        3: fail_with_request(RequestNop);
        1: fail_with_request(RequestLinkReset);
        1: fail_with_request(RequestDisabled);
      endcase
    end
    ask_adapter_for(RequestActive);
    env.m_rdi_agent.link.wait_for_status(StatusActive);
    #DRAIN_TIME;
  endtask

  // Failure occurs together with the request, so an exit from Active may
  // already have started
  local task fail_with_request(state_request_e request);
    ask_adapter_for(RequestNop);
    adapter_cfg.request_delay.set_range(0, 0);
    fork
      if (request != RequestNop) ask_adapter_for(request);
      begin
        if (request != RequestNop)
          wait (env.m_rdi_agent.link.request == request);
        adapter_cfg.request_delay.set_range(LONG_DELAY, LONG_DELAY);
        env.training.report_failure();
        env.m_rdi_agent.link.wait_for_status(StatusLinkError);
        leave_linkerror(request);
      end
    join
  endtask

  local task leave_linkerror(state_request_e request);
    bit has_left;
    #((adapter_cfg.linkerror_residency + $urandom_range(CLOCKS_AHEAD)) *
      CLOCK_PERIOD);
    env.training.wait_for_trainerror();
    if (request == RequestNop)
      adapter_cfg.request_delay.set_range(0, CLOCKS_AHEAD);
    fork begin
      if (request == RequestNop && $urandom_range(1))
        fork
          ask_adapter_for(RequestActive);
        join_none
      fork
        begin
          env.training.end_linkerror();
          has_left = 1;
        end
        #FOLLOW_LIMIT;
      join_any
      if (!has_left) disable fork;
    end join
    if (!has_left)
      `uvm_error("reset_not_followed",
                 "expected RDI to leave LinkError by the PHY's request")
  endtask
endclass
