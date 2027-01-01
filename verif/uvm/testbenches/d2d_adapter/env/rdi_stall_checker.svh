typedef enum int {
  RdiStallAnswered,
  RdiStallAnswerEnds
} rdi_stall_rule_e;

// Checks the Adapter's part of the stall handshake on RDI. "A complete
// stallreq/stallack handshake is defined as the completion of all four phases",
// so each pl_stallreq has to get its lp_stallack, and each lp_stallack has to
// end. The spec has no time for either
class rdi_stall_checker extends adapter_checker #(rdi_stall_rule_e);
  `uvm_component_utils(rdi_stall_checker)

  // Limit of the testbench in clocks of the transmit clock, for a link that
  // makes progress. Only clocks count in which the Adapter isn't waiting for
  // another agent
  localparam int unsigned PATIENCE_CLOCKS = 500;

  local virtual fdi_if fdi_vif;
  local virtual rdi_if rdi_vif;

  local int unsigned answer_clocks;
  local int unsigned end_clocks;
  local int unsigned longest_answer;
  local int unsigned longest_end;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function string rule_name(rdi_stall_rule_e rule);
    return rule.name();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual fdi_if)::get(this, "", "vif", fdi_vif) ||
        !uvm_config_db #(virtual rdi_if)::get(this, "", "vif", rdi_vif))
      `uvm_fatal("no_interface", "no fdi_if or rdi_if named vif")
  endfunction

  virtual function void restart();
    answer_clocks = 0;
    end_clocks = 0;
  endfunction

  // Pins of the sender change with the transmit clock
  virtual task run_phase(uvm_phase phase);
    forever @(rdi_vif.monitor_transmit_cb)
      if (rdi_vif.reset === 0 &&
          rdi_vif.monitor_transmit_cb.down_is_cleared === 0)
        follow_stall(rdi_vif.monitor_transmit_cb.pins);
  endtask

  local function void follow_stall(layer_pins_s rdi);
    if (rdi.pl_stallreq === 1 && rdi.lp_stallack === 0) begin
      if (waits_for_others(rdi)) return;
      answer_clocks++;
      if (answer_clocks != PATIENCE_CLOCKS) return;
    end
    if (answer_clocks != 0)
      judge(RdiStallAnswered, "lp_stallack", answer_clocks, longest_answer);
    if (rdi.pl_stallreq === 0 && rdi.lp_stallack === 1) begin
      end_clocks++;
      if (end_clocks != PATIENCE_CLOCKS) return;
    end
    if (end_clocks != 0)
      judge(RdiStallAnswerEnds, "the end of lp_stallack", end_clocks,
            longest_end);
  endfunction

  // PHY hasn't accepted a word with pl_trdy yet, or the Protocol Layer has
  // to complete its own Flit first. While the Protocol Layer still holds the
  // answer to an earlier stall, a new stall can't begin. "A rising edge on
  // pl_stallreq must only occur when lp_stallack is de-asserted."
  local function bit waits_for_others(layer_pins_s rdi);
    return rdi.lp_valid === 1 && rdi.lp_irdy === 1 && rdi.pl_trdy === 0 ||
           fdi_vif.pl_stallreq === 1 && fdi_vif.lp_stallack === 0 ||
           fdi_vif.pl_stallreq === 0 && fdi_vif.lp_stallack === 1;
  endfunction

  local function void judge(rdi_stall_rule_e rule, string what,
                            ref int unsigned clocks, ref int unsigned longest);
    if (clocks > longest) longest = clocks;
    `AGENT_CHECK_RULE(rule, clocks < PATIENCE_CLOCKS,
                ("expected %s within our own patience of %0d clocks, %s",
                 what, PATIENCE_CLOCKS, "actual none"))
    clocks = 0;
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("rdi_stalls", $sformatf(
        "the longest answer took %0d clocks, its end %0d, still open %0b",
        longest_answer, longest_end, answer_clocks != 0 || end_clocks != 0),
        UVM_LOW)
  endfunction
endclass
