// Records how far a PM request of the remote is from the entry of FDI from
// Retrain into Active
class refusal_moment_watch extends adapter_checker;
  local realtime asked_at;
  local realtime active_at;

  `uvm_component_utils(refusal_moment_watch)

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

  virtual function void note_message(sideband_packet packet);
    if (packet.direction == SidebandDirectionFromRemote &&
        packet.message inside {SidebandMsgLinkMgmtAdapter0ReqL1,
                               SidebandMsgLinkMgmtAdapter0ReqL2})
      asked_at = $realtime;
  endfunction

  virtual function void note_fdi_change(logic [3:0] from, layer_event item);
    if (from == StatusRetrain && link.fdi == StatusActive) active_at = $realtime;
  endfunction

  // Clocks from the entry to the request, negative if the request was first
  function int clocks_after_entry();
    return $rtoi((asked_at - active_at) / cfg.clock_period);
  endfunction
endclass
