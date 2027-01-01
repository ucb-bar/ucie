// Restricts the Adapter to what the design requires with three clocks. The
// transmitter detects the end of Active late, so Reset has to wait for that,
// unless the state ended during the stall or passed through LinkError.
class reset_entry_guard extends uvm_component implements protocol_watcher;
  protocol_env_config cfg;
  layer_permission permission;
  virtual clock_reset_if clock_reset_vif;

  local bit has_to_wait;
  local crossing_round active_round;

  // Time for which the transmit clock may be stopped before the Adapter
  // restarts it for the crossing
  local int unsigned patience;
  local int unsigned clocks_waited;

  localparam int unsigned PATIENCE_MOST = 100;

  `uvm_component_utils(reset_entry_guard)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    active_round = crossing_round::type_id::create("active_round");
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual clock_reset_if)::get(
            this, "", "clock_reset_vif", clock_reset_vif))
      `uvm_fatal("no_interface", "no clock_reset_if named clock_reset_vif")
  endfunction

  virtual function void restart();
    has_to_wait = 0;
    active_round.edges = cfg.m_fdi_agent_cfg.crossing_edges;
    active_round.clear();
    let_go();
  endfunction

  local function void let_go();
    permission.set_entry(StatusReset, !has_to_wait);
    clock_reset_vif.transmit_is_awaited = has_to_wait && clocks_waited > patience;
  endfunction

  // Entry to Reset is always blocked in Active, because the driver may change
  // the state before this component detects the exit. No state machine goes
  // directly from Active to Reset.
  virtual function void check_clock(protocol_pins_s past, protocol_pins_s now);
    logic [3:0] status = now.fdi.pl_state_sts;
    active_round.note_control_edge(is_active(status));
    if (is_active(status)) has_to_wait = 1;
    else if (is_active(past.fdi.pl_state_sts)) begin
      patience = $urandom_range(PATIENCE_MOST);
      clocks_waited = 0;
      if (past.fdi.lp_stallack && now.fdi.lp_stallack) has_to_wait = 0;
    end
    if (status == StatusLinkError) has_to_wait = 0;
    if (!is_active(status)) begin
      clocks_waited++;
      if (!active_round.is_lately()) has_to_wait = 0;
    end
    let_go();
  endfunction

  virtual function void check_reset_exit(protocol_pins_s now);
  endfunction

  virtual function void check_transmit_reset_exit(protocol_pins_s now,
                                                  protocol_words_s words);
  endfunction

  virtual function void check_transmit_clock(
      protocol_pins_s past, protocol_pins_s now, protocol_words_s past_words,
      protocol_words_s words);
    active_round.note_transmit_edge(is_active(now.fdi.pl_state_sts));
  endfunction

  virtual function void check_receive_clock(
      protocol_pins_s past, protocol_pins_s now, protocol_words_s words);
  endfunction

  virtual function void check_end();
  endfunction
endclass
