// Link fails while a request of the block is open, and its timeout is
// disabled or longer than the time in LinkError. Software must not use such a
// setting, but the block may only wait in that case. It must return once the
// remote responds
class rdi_unanswered_request_test extends rdi_held_answer_test;
  localparam int unsigned LONGEST_TIMEOUT = 24'hFFFFFF;
  localparam int unsigned STAY_MOST = 1000;
  localparam int unsigned STAYS_MOST = 3;

  // After that, both the LinkError request and the exit take only a short time
  localparam realtime RETURN_LIMIT = 10us;

  `uvm_component_utils(rdi_unanswered_request_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void choose_timers();
    handshake_timeout = 0;
    if ($urandom_range(1))
      handshake_timeout = $urandom_range(LONGEST_TIMEOUT, LONGEST_TIMEOUT / 2);
    adapter_cfg.linkerror_residency = $urandom_range(STAY_MOST, 1);
  endfunction

  protected virtual task react(sideband_msg_e request);
    fail_link();
    repeat ($urandom_range(STAYS_MOST)) begin
      #(STAY_MOST * CLOCK_PERIOD);
      if (env.m_rdi_agent.link.status != StatusLinkError)
        `uvm_error("linkerror_left", $sformatf(
            "expected LinkError until %s has a response, actual %s",
            request.name(), status_name(env.m_rdi_agent.link.status)))
    end
    partner.forget_requests();
    answer(request);
    expect_return(request);
  endtask

  local task expect_return(sideband_msg_e request);
    fork begin
      fork
        wait (env.m_rdi_agent.link.status != StatusLinkError);
        begin
          #RETURN_LIMIT;
          `uvm_error("LayerLinkErrorHeldWhileRequested", $sformatf(
              "expected RDI to leave LinkError within %0t of the response to %s",
              RETURN_LIMIT, request.name()))
        end
      join_any
      disable fork;
    end join
  endtask
endclass
