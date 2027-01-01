// Remote never responds, and the two registers hold the 8 and 16 ms of the
// spec at the clock of this testbench, so the counters use all their bits. With
// the timeout disabled the block waits for longer than the range of its
// counters, and no timeout may occur
class rdi_full_timeout_test extends rdi_silent_remote_test;
  localparam int unsigned TIMEOUT_LEAST = 24'h800000;
  localparam int unsigned TIMEOUT_MOST = 24'hA00000;
  localparam int unsigned COUNTER_END = 24'hFFFFFF;
  localparam int unsigned CLOCKS_BEYOND = 1000;
  localparam int unsigned OFF_PERCENT = 40;
  localparam time FULL_TIME_LIMIT = 200ms;

  `uvm_component_utils(rdi_full_timeout_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    rounds = 1;
    other_ends = 0;
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    uvm_top.set_timeout(FULL_TIME_LIMIT);
  endfunction

  static function int unsigned draw_timeout();
    return happens(OFF_PERCENT) ? 0
                                : $urandom_range(TIMEOUT_MOST, TIMEOUT_LEAST);
  endfunction

  protected virtual function void choose_timers();
    handshake_timeout = draw_timeout();
    adapter_cfg.linkerror_residency = handshake_timeout == 0 ? COUNTER_END :
        $urandom_range(COUNTER_END, handshake_timeout + 1);
  endfunction

  // Time in LinkError must end as well
  virtual task run_stimulus();
    super.run_stimulus();
    if (handshake_timeout == 0) begin
      fail_link();
      #((COUNTER_END + CLOCKS_BEYOND) * CLOCK_PERIOD);
    end
    ask_adapter_for(RequestActive);
    env.m_rdi_agent.link.wait_for_status(StatusActive);
    #DRAIN_TIME;
  endtask

  protected virtual task react(sideband_msg_e request);
    logic [3:0] before_wait = env.m_rdi_agent.link.status;
    if (handshake_timeout != 0) begin
      super.react(request);
      return;
    end
    #((COUNTER_END + CLOCKS_BEYOND) * CLOCK_PERIOD);
    if (env.m_rdi_agent.link.status != before_wait)
      `uvm_error("endless_wait", $sformatf(
          "expected %s until %s has a response, actual %s",
          status_name(before_wait), request.name(),
          status_name(env.m_rdi_agent.link.status)))
    end_silence();
  endtask

  // Stall would restart the long time
  protected virtual task put_off(sideband_msg_e request,
                                 inout realtime last_heard);
  endtask
endclass
