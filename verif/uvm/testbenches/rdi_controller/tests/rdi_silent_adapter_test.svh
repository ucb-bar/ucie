// Adapter doesn't respond to `pl_stallreq` and `pl_clk_req` for longer than
// the PHY's timeout. RDI may wait or enter LinkError, and must return once the
// Adapter responds again
class rdi_silent_adapter_test extends rdi_controller_test;
  localparam int unsigned USUAL_DELAY_MOST = 10;

  // Time for a training and for each wait that may have started earlier
  localparam realtime TRAINING_LIMIT = 200us;

  protected int unsigned rounds = 8;

  // As a multiple of the shortest time without a response
  protected int unsigned silences_most = 3;

  `uvm_component_utils(rdi_silent_adapter_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);

    // Remote waits as long as the Adapter doesn't respond
    remote_cfg.local_may_be_late = 1;
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.training.has_own_events = 0;
    env.timeouts.has_silent_adapter = 1;
  endfunction

  // Shortest time without a response, in clocks
  protected virtual function int unsigned silence();
    return handshake_timeout;
  endfunction

  // Derived test with a long time in LinkError adds that time
  protected virtual function realtime return_limit();
    return TRAINING_LIMIT;
  endfunction

  virtual task run_stimulus();
    fork
      remote.start(env.m_remote_agent.sequencer);
    join_none
    repeat (rounds) begin
      return_to_active();
      adapter_cfg.acknowledge_delay.set_range(
          silence(), silences_most * silence());
      leave_active();
      #($urandom_range(2 * silence()) * CLOCK_PERIOD);
      adapter_cfg.acknowledge_delay.set_range(0, USUAL_DELAY_MOST);
    end
    return_to_active();
    #DRAIN_TIME;
  endtask

  protected virtual task leave_active();
    randcase
      1: remote.ask_from_active(SidebandMsgLinkMgmtRdiReqRetrain);
      1: remote.ask_from_active(SidebandMsgLinkMgmtRdiReqLinkReset);
      1: remote.ask_from_active(SidebandMsgLinkMgmtRdiReqDisable);
      1: env.training.ask_for_retrain();
      1: env.training.report_failure();
      1: ask_adapter_for(RequestRetrain);
      1: ask_adapter_for(RequestLinkReset);
    endcase
  endtask

  local task return_to_active();
    realtime limit = return_limit();
    fork begin
      fork
        while (env.m_rdi_agent.link.status !== StatusActive) begin
          ask_adapter_for(RequestActive);
          #MESSAGE_TIME;
        end
        begin
          #limit;
          `uvm_error("not_back", $sformatf(
              "expected Active within %0t of the Adapter's return, actual %s",
              limit, status_name(env.m_rdi_agent.link.status)))
        end
      join_any
      disable fork;
    end join
  endtask
endclass
