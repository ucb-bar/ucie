// Timeout report checker with injected faults. They hide every report, add a
// report for each message of the remote, or take an overtaken request for the
// cause. Another one hides that the remote is informed of LinkError. Two more
// shift a report to one clock before the time limit or one clock after the
// response
class faulty_timeout_checker extends timeout_report_checker;
  local bit is_hidden;
  local bit is_invented;
  local bit blames_active;
  local bit hides_telling;
  local bit is_early;
  local bit is_late;
  local int unsigned moments;

  `uvm_component_utils(faulty_timeout_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    is_hidden = $test$plusargs("error=hides_timeout_report");
    is_invented = $test$plusargs("error=invents_timeout_report");
    blames_active = $test$plusargs("error=blames_overtaken_active");
    hides_telling = $test$plusargs("error=hides_link_error_told");
    is_early = $test$plusargs("error=reports_timeout_early");
    is_late = $test$plusargs("error=reports_behind_the_answer");
  endfunction

  protected virtual function void note_report();
    if (!is_hidden) super.note_report();
  endfunction

  protected virtual function void judge_overtaken(bit is_reported);
    super.judge_overtaken(is_reported || blames_active);
  endfunction

  protected virtual function void judge_telling(bit is_offered);
    moments++;
    super.judge_telling(is_offered && !hides_telling);
  endfunction

  function bit has_struck();
    return !(hides_telling || is_early || is_late) || moments != 0;
  endfunction

  virtual function void write_timeout(sideband_packet packet);
    super.write_timeout(packet);
    if (is_invented && packet.direction == SidebandDirectionFromRemote) super.note_report();
    if (answered_at == $realtime && packet.direction == SidebandDirectionFromRemote)
      report_near_answer();
  endfunction

  // Response arrives in the clock in which the report could be visible, or
  // one clock earlier
  local function void report_near_answer();
    int unsigned clocks = int'(($realtime - answered_since) / clock_period);
    if (is_early && clocks == phy_control_vif.handshake_timeout) begin
      moments++;
      super.note_report();
    end
    if (is_late && clocks == phy_control_vif.handshake_timeout) begin
      moments++;
      fork
        begin
          @(phy_control_vif.driver_cb);
          super.note_report();
        end
      join_none
    end
  endfunction
endclass
