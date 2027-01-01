// Protocol Layer of one die is slow to withdraw its answer to a stall when
// a LinkError occurs, so FDI stays in LinkError while RDI is already back in
// Reset and trains. Then the remote requests LinkError again, or LinkReset or
// Disabled. FDI has to stay in a new error for as long as RDI does, and has to
// show the other two states before RDI may leave them.
class ucie_error_held_vseq extends ucie_asked_early_vseq;
  // Time for which FDI is held after the remote's request
  localparam realtime HOLD_TIME  = 5us;
  localparam realtime SHOW_LIMIT = 2us;
  localparam realtime DOWN_STAY  = 5us;

  `uvm_object_utils(ucie_error_held_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  protected virtual task ask_in_all(ask_t request_method);
    for (int die = 0; die < NUM_DIES; die++)
      if (links_up()) ask_behind_error(request_method, die);
  endtask

  local task ask_behind_error(ask_t request_method, int die);
    ucie_protocol_seq protocol = ucie_protocol_seq::type_id::create("protocol");
    virtual fdi_if    fdi_vif  = p_sequencer.m_fdi_monitor[die].fdi_vif;
    int               remote   = NUM_DIES - 1 - die;
    string            where    = {request_method.state.name(), " on ",
                                  ucie_env_cfg::die_name(die),
                                  " with FDI still in LinkError"};
    foreach (cfg.log[i]) begin
      p_sequencer.m_down_checker[i].link_error_ok = 1;
      p_sequencer.m_down_checker[i].in_race       = 1;
    end
    fdi_vif.keeps_stall = 1;

    // Transition to LinkReset starts with a stall
    request(die, LinkDownReset);
    wait_for_stall(fdi_vif);
    protocol.error = 1;
    start_on(die, protocol);
    #(DOWN_REST);
    foreach (cfg.log[i]) check_states(i, FdiStateLinkError);
    #(ERROR_TIME);
    for (int i = 0; i < NUM_DIES; i++) request(i, LinkDownStays);
    if (request_method.state != FdiStateLinkError)
      cfg.link_cfg[remote].link_vif.drop_packets(
        sb_packet::match_message(sb_packet::OP_MSG, ASK_ACTIVE),
        sb_packet::message_bits());
    fork
      train_links(1);
      begin
        wait_for_state(die, LtsmStateParam);
        if (p_sequencer.m_fdi_monitor[die].status != FdiStateLinkError ||
            rdi_state(die) != FdiStateReset)
          `uvm_error("error_held_case", $sformatf(
            "expected FDI in LinkError and RDI in RESET, they are in %s and %s",
            p_sequencer.m_fdi_monitor[die].status.name(), rdi_state(die).name()))
        ask_on_wire(request_method, die, where);
        #(HOLD_TIME);
        let_go(request_method, die, where);
        bring_along(request_method, remote);
        foreach (cfg.log[i]) cfg.log[i].taken_down = 1;
      end
    join
    fdi_vif.keeps_stall = 0;
    foreach (cfg.link_cfg[i]) cfg.link_cfg[i].link_vif.release_packets();
    start_again(where);
    foreach (cfg.log[i]) begin
      p_sequencer.m_down_checker[i].link_error_ok = 0;
      p_sequencer.m_down_checker[i].in_race       = 0;
    end
  endtask

  local task wait_for_stall(virtual fdi_if fdi_vif);
    realtime start = $realtime;
    while (!fdi_vif.stall_kept && $realtime - start < SHOW_LIMIT) #(CYCLE);
    if (!fdi_vif.stall_kept)
      `uvm_error("error_held_case", "expected a stall on the way to LinkReset")
  endtask

  // From here on FDI can leave LinkError, but has to follow the state of RDI.
  // RDI stays in the state of the remote's request, as Active isn't requested
  // after it.
  local task let_go(ask_t request_method, int die, string where);
    virtual fdi_if fdi_vif = p_sequencer.m_fdi_monitor[die].fdi_vif;
    realtime       start   = $realtime;
    fdi_vif.keeps_stall = 0;
    while (p_sequencer.m_fdi_monitor[die].status != request_method.state &&
           $realtime - start < SHOW_LIMIT) #(LOOK_TIME);
    if (p_sequencer.m_fdi_monitor[die].status != request_method.state)
      `uvm_error("error_held_shows", $sformatf(
        "expected FDI in %s after %s, it is in %s with RDI in %s",
        request_method.state.name(), where, p_sequencer.m_fdi_monitor[die].status.name(),
        rdi_state(die).name()))
    if (request_method.state == FdiStateLinkError) return;
    #(DOWN_STAY);
    check_states(die, request_method.state);
  endtask
endclass
