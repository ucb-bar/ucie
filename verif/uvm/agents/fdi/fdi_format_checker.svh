typedef enum int {
  FdiFormatStreamDownLegal,
  FdiFormatStreamUpLegal,
  FdiFormatUnusedPinsLow
} fdi_format_rule_e;

// Checks for the only supported stream ID, and that the pins without a use in
// Raw Format stay low
class fdi_format_checker extends layer_pin_checker #(fdi_format_rule_e);
  `uvm_component_utils(fdi_format_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function string rule_name(fdi_format_rule_e rule);
    return rule.name();
  endfunction

  virtual function void check_clock(layer_pins_s past, layer_pins_s now);
    `AGENT_CHECK_RULE(FdiFormatUnusedPinsLow,
                !now.lp_corrupt_crc && !now.lp_dllp_valid &&
                !now.pl_dllp_valid && !now.pl_flit_cancel &&
                !now.pl_phyinl1 && !now.pl_phyinl2,
                ("expected no DLLP, CRC, cancel or sleep, actual %0p", now))
  endfunction

  virtual function void check_transmit_clock(layer_pins_s past,
                                             layer_pins_s now);
    if (now.lp_valid)
      `AGENT_CHECK_RULE(FdiFormatStreamDownLegal, now.lp_stream == STREAM_STACK_0_STREAMING,
                  ("expected lp_stream 0x%02h, actual 0x%02h",
                   STREAM_STACK_0_STREAMING, now.lp_stream))
  endfunction

  virtual function void check_receive_clock(layer_pins_s past,
                                            layer_pins_s now);
    if (now.pl_valid)
      `AGENT_CHECK_RULE(FdiFormatStreamUpLegal, now.pl_stream == STREAM_STACK_0_STREAMING,
                  ("expected pl_stream 0x%02h, actual 0x%02h",
                   STREAM_STACK_0_STREAMING, now.pl_stream))
  endfunction
endclass
