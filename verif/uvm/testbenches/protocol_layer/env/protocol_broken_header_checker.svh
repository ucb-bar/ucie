typedef enum int {
  ProtocolBrokenHeaderReportedOnce,
  ProtocolBrokenHeaderNextPacketAccepted
} protocol_broken_header_rule_e;

// One corrupted packet is one error, regardless of what follows it. The error
// checker verifies that no credit is returned.
class protocol_broken_header_checker extends
    protocol_checker #(protocol_broken_header_rule_e);
  `uvm_component_utils(protocol_broken_header_checker)

  local bit is_counting;
  local string what;
  local int unsigned reports;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function string rule_name(protocol_broken_header_rule_e rule);
    return rule.name();
  endfunction

  virtual function void check_clock(protocol_pins_s past, protocol_pins_s now);
    if (!is_counting) return;
    if (now.fdi.lp_linkerror && !past.fdi.lp_linkerror) reports++;
  endfunction

  function void start_packet(string what);
    this.what = what;
    reports = 0;
    is_counting = 1;
  endfunction

  function void end_packet();
    is_counting = 0;
    `uvm_info("bad_packet", $sformatf("%s: %0d reports", what, reports),
              UVM_LOW)
    `AGENT_CHECK_RULE(ProtocolBrokenHeaderReportedOnce, reports == 1,
                ("%s expected lp_linkerror to rise once, actual %0d times",
                 what, reports))
  endfunction

  // Spec defines no response to an incomplete header
  function void end_partial_header();
    is_counting = 0;
    `AGENT_CHECK_RULE(ProtocolBrokenHeaderReportedOnce, reports <= 1,
                ("%s expected lp_linkerror to rise once at most, actual %0d",
                 what, reports))
  endfunction

  function void end_accepted_packet();
    is_counting = 0;
    `AGENT_CHECK_RULE(ProtocolBrokenHeaderNextPacketAccepted, reports == 0,
                ("%s expected no rise of lp_linkerror, actual %0d times",
                 what, reports))
  endfunction
endclass
