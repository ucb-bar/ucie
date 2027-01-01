// Training ends before the block can request the Adapter's clock. An Adapter
// with its clocks off must still be informed that a training was attempted
class rdi_short_training_test extends rdi_controller_test;
  localparam int unsigned ROUNDS = 20;

  // Acknowledge therefore stays high after its request for longer than the
  // training lasts
  localparam int unsigned ACKNOWLEDGE_LEAST = 8;
  localparam int unsigned ACKNOWLEDGE_MOST = 30;

  `uvm_component_utils(rdi_short_training_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if ($test$plusargs("error=") && !leaves_fault_out)
      layer_clock_checker::type_id::set_type_override(
          faulty_clock_checker::get_type());
    adapter_cfg.acknowledge_delay.set_range(ACKNOWLEDGE_LEAST,
                                            ACKNOWLEDGE_MOST);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    env.training.has_own_events = 0;
  endfunction

  virtual task run_stimulus();
    fork
      remote.start(env.m_remote_agent.sequencer);
    join_none
    situation_log::expect_one("training_over_before_clock_request");

    // Block holds `pl_clk_req` while the Adapter requests Active, so the
    // Adapter makes no request in these rounds. Only the last round can end in
    // LinkError, as the Adapter must request the exit from it
    for (int unsigned round = 1; round <= ROUNDS; round++) begin
      env.training.fails_with_linkerror = round == ROUNDS;
      env.training.fails_at_once = 1;
      wait (!env.training.fails_at_once ||
            env.m_rdi_agent.link.status == StatusLinkError);
    end
    while (env.m_rdi_agent.link.status != StatusActive)
      ask_adapter_for(RequestActive);
    #DRAIN_TIME;
  endtask

  protected virtual function bit was_injected();
    faulty_clock_checker faulty_clock;
    if (!$cast(faulty_clock,
               uvm_top.find("*.m_rdi_agent.monitor.clock_checker")))
      return super.was_injected();
    return faulty_clock.moments != 0;
  endfunction
endclass
