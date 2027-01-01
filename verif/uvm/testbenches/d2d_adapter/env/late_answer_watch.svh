// Records which requests of the remote arrived with RDI in Reset, and whether
// RDI then took longer than the timeout of the remote to enter Active
class late_answer_watch extends adapter_checker;
  local realtime asked_at[sideband_msg_e];
  local realtime active_at;

  `uvm_component_utils(late_answer_watch)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // This class checks no rule
  virtual function string rule_name(no_rule_e rule);
    return rule.name();
  endfunction

  // Without a rule the report is empty, and no rule is reported as never
  // checked
  virtual function void report_phase(uvm_phase phase);
  endfunction

  virtual function void restart();
    asked_at.delete();
  endfunction

  virtual function void note_message(sideband_packet packet);
    if (packet.direction != SidebandDirectionFromRemote || packet.is_stall())
      return;
    if (link.rdi == StatusReset) asked_at[packet.message] = packet.start_time;
    else asked_at.delete(packet.message);
  endfunction

  virtual function void note_rdi_change(logic [3:0] from, layer_event item);
    if (link.rdi == StatusActive) active_at = $realtime;
    else asked_at.delete();
  endfunction

  // Once RDI is in Active the Adapter has the same time again and no more
  function bit take_outlasted(sideband_msg_e request);
    realtime limit = cfg.m_remote_agent_cfg.response_limit;
    if (!asked_at.exists(request)) return 0;
    take_outlasted = active_at - asked_at[request] > limit &&
                     $realtime - active_at <= limit;
    asked_at.delete(request);
  endfunction
endclass
