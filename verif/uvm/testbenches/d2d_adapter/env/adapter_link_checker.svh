// "Any data presented on the interface must be accepted by the physical layer
// until the rising edge of lp_stallack. pl_trdy is not required to be asserted
// consecutively". Both sides agree on an exit only after the stalls are
// acknowledged, so the remote's request waits while the PHY delays such a word.
// This is negligible against 8 ms, but the timeouts of these runs are some 100
// clocks
class adapter_link_checker extends sideband_link_checker;
  localparam realtime SPEC_TIMEOUT = 8ms;

  adapter_env_config env_cfg;

  local virtual fdi_if fdi_vif;
  local virtual rdi_if rdi_vif;

  // Clock times at which a word waited, latest last
  local realtime waits[$];
  local int unsigned uses;
  local realtime longest;

  `uvm_component_utils(adapter_link_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual fdi_if)::get(this, "", "vif", fdi_vif) ||
        !uvm_config_db #(virtual rdi_if)::get(this, "", "vif", rdi_vif))
      `uvm_fatal("no_interface", "no fdi_if or rdi_if named vif")
  endfunction

  // Both layers may delay a word at the same time, which counts once
  virtual task run_phase(uvm_phase phase);
    if (env_cfg.handshake_timeout >= SPEC_TIMEOUT) return;
    forever @(rdi_vif.monitor_cb) begin
      if (!keeps_word_waiting(rdi_vif.monitor_cb.pins) &&
          !keeps_word_waiting(fdi_vif.monitor_cb.pins)) continue;
      waits.push_back($realtime);

      // A longer wait violates LayerStallPendingWordAccepted and extends no
      // limit
      if (waits.size() > env_cfg.m_rdi_agent_cfg.stall_accept_clocks)
        void'(waits.pop_front());
    end
  endtask

  local function bit keeps_word_waiting(layer_pins_s pins);
    return pins.pl_stallreq === 1 && pins.lp_stallack === 0 &&
           pins.lp_valid === 1 && pins.lp_irdy === 1 && pins.pl_trdy === 0 &&
           is_active(pins.pl_state_sts);
  endfunction

  protected virtual function realtime excused_wait(
      sideband_direction_e answering, realtime elapsed);
    realtime since = $realtime - elapsed;
    realtime excused = 0;
    if (answering != SidebandDirectionToRemote) return 0;
    foreach (waits[i]) if (waits[i] > since) excused += env_cfg.clock_period;
    if (elapsed > cfg.response_limit &&
        elapsed <= cfg.response_limit + excused) begin
      uses++;
      if (elapsed > longest) longest = elapsed;
    end
    return excused;
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("rule_excused", $sformatf(
        "%s excused %0d", rule_id(SidebandLinkResponseInTime), uses),
        UVM_LOW)
    if (uses != 0)
      `uvm_info("word_kept_waiting", $sformatf(
          "an answer took %0t, limit %0t without the wait for pl_trdy",
          longest, cfg.response_limit), UVM_LOW)
  endfunction
endclass
