// The Adapter requests Active, and then LinkReset or Disabled once one die has
// responded to the other or when the remote is about to send its request. Often
// it withdraws that request a few clocks later. The remote still reaches Active
// and may request a Retrain at once, which this die must follow
class rdi_changed_entry_test extends rdi_controller_test;
  localparam int unsigned ROUNDS = 40;
  localparam int unsigned ROUNDS_EXTRA = 200;
  localparam int unsigned RETRAIN_PERCENT = 75;
  localparam int unsigned TAKES_BACK_PERCENT = 75;

  // RDI needs only a few clocks from the last message to Active
  localparam int unsigned DELAY_MOST = 4;

  // Adapter may stay in NOP for some time before the next request
  localparam int unsigned REQUEST_MOST = 400;

  `uvm_component_utils(rdi_changed_entry_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    adapter_cfg.request_delay.set_range(
        0, $urandom_range(1) ? DELAY_MOST : REQUEST_MOST);

    // Responses that arrive close together leave only a few clocks for the
    // change
    if ($urandom_range(1)) remote_cfg.response_delay.set_range(0, DELAY_MOST);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.training.has_own_events = 0;
    env.training.is_loss_hidden = $urandom_range(1);
  endfunction

  virtual task run_stimulus();
    fork
      remote.start(env.m_remote_agent.sequencer);
    join_none
    situation_log::expect_one("entry_changed");
    situation_log::expect_one("change_taken_back");
    situation_log::expect_one("retrain_before_active");
    repeat (ROUNDS) change_entry();

    // Injected fault may need a case that is rare with some delays
    repeat (ROUNDS_EXTRA) if (!was_injected()) change_entry();
    #DRAIN_TIME;
  endtask

  local task change_entry();
    fork
      ask_adapter_for(RequestActive);
    join_none
    fork
      change_mind();
      retrain_from_remote();
    join
    ask_adapter_for(RequestActive);
    env.m_rdi_agent.link.wait_for_status(StatusActive);
    wait_a_while();
    leave_active();
  endtask

  local task change_mind();
    randcase
      2: remote.rdi.wait_for_first_answer();
      2: remote.rdi.wait_for_active();
      1: env.training.wait_for_bring_up();
    endcase
    wait_a_while();
    if (env.m_rdi_agent.link.status !== StatusActive)
      situation_log::note("entry_changed");
    fork
      ask_adapter_for($urandom_range(1) ? RequestLinkReset
                                        : RequestDisabled);
      if (happens(TAKES_BACK_PERCENT)) take_back();
    join
  endtask

  // Has no effect once RDI has changed its state. Without a wait the request
  // may be visible for a single clock
  local task take_back();
    layer_link_status link = env.m_rdi_agent.link;
    if ($urandom_range(1)) begin
      wait (link.request inside {RequestLinkReset, RequestDisabled} ||
            link.status inside {StatusLinkReset, StatusDisabled});
      wait_a_while();
    end
    if (link.status inside {StatusReset, StatusRetrain})
      situation_log::note("change_taken_back");
    ask_adapter_for(RequestActive, 1);
  endtask

  local task retrain_from_remote();
    wait_for_remote();
    if (!happens(RETRAIN_PERCENT)) return;
    #MESSAGE_TIME;
    wait_a_while();
    if (env.m_rdi_agent.link.status !== StatusActive)
      situation_log::note("retrain_before_active");
    remote.ask_from_active(SidebandMsgLinkMgmtRdiReqRetrain);
  endtask

  // If this die leaves before it has responded, the remote never reaches Active
  local task wait_for_remote();
    fork begin
      fork
        remote.rdi.wait_for_active();
        wait (env.m_rdi_agent.link.status inside {StatusLinkReset,
                                              StatusDisabled});
      join_any
      disable fork;
    end join
  endtask

  // Next round needs an entry into Active from Retrain or from Reset
  local task leave_active();
    if (env.m_rdi_agent.link.status !== StatusActive) return;
    ask_adapter_for($urandom_range(1) ? RequestRetrain : RequestLinkReset);
  endtask

  local task wait_a_while();
    repeat ($urandom_range(DELAY_MOST)) @(posedge clock_reset_vif.clock);
  endtask
endclass
