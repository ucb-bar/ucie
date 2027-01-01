// PHY still raises pl_trdy during the stall and lowers it before
// pl_stallreq falls. Then it leaves Active, so that pl_trdy didn't mean that
// the link continues
class adapter_stalled_ready_test extends adapter_base_test;
  `uvm_component_utils(adapter_stalled_ready_test)

  localparam int unsigned ALWAYS = 100;
  localparam int unsigned READY_CLOCKS_MOST = 6;
  localparam int unsigned WAIT_MOST = 6;
  localparam int unsigned GAP_MOST = 60;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void configure();
    super.configure();
    cfg.m_rdi_agent_cfg.ready_after_stallack_most = READY_CLOCKS_MOST;
    cfg.m_rdi_agent_cfg.transition_delay.set_range(0, WAIT_MOST);
    cfg.m_rdi_agent_cfg.early_release_percent = ALWAYS;
    cfg.m_rdi_agent_cfg.early_release_gap.set_range(0, GAP_MOST);
    cfg.m_rdi_agent_cfg.carry_on_percent = 0;
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    return adapter_stalled_ready_sequence::type_id::create("stimulus");
  endfunction

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    if (env.phy_pins.exits_after_stalled_ready == 0)
      `uvm_error("situation_not_reached",
                 "RDI never left Active after pl_trdy under a stall")
  endfunction
endclass
