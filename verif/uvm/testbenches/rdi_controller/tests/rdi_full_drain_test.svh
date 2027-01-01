// PHY fails while the Adapter still has to acknowledge a stall. "It must
// provide pl_trdy to the upper layer to drain the packets", and LinkError keeps
// `pl_trdy` high until the Adapter responds or the full time limit has passed.
// With the timeout disabled the wait exceeds the range of the block's counter
class rdi_full_drain_test extends rdi_full_silence_test;
  // Maximum time from the stall to the failure
  localparam int unsigned HEAD_START_MOST = 100;

  `uvm_component_utils(rdi_full_drain_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    situation_log::expect_one("failure_in_unanswered_stall");
  endfunction

  protected virtual task leave_active();

    // Adapter acknowledges its clock at once, otherwise the stall would
    // start late
    adapter_cfg.acknowledge_delay.set_range(0, USUAL_DELAY_MOST);
    env.training.ask_for_retrain();
    wait (env.m_rdi_agent.driver.layer_vif.pl_clk_req === 1 &&
          env.m_rdi_agent.driver.layer_vif.lp_clk_ack === 1);
    adapter_cfg.acknowledge_delay.set_range(silence(), silence());
    wait (env.m_rdi_agent.link.asks_for_stall);
    #($urandom_range(HEAD_START_MOST) * CLOCK_PERIOD);
    env.training.report_failure();
    env.m_rdi_agent.link.wait_for_status(StatusLinkError);
    if (env.m_rdi_agent.link.asks_for_stall)
      situation_log::note("failure_in_unanswered_stall");
  endtask
endclass
