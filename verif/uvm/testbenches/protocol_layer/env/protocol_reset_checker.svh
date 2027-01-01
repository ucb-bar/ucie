typedef enum int {
  ProtocolResetControlLowOutOfReset,
  ProtocolResetWordLowOutOfReset
} protocol_reset_rule_e;

// Checks the pins of the block at the end of its reset, each in the clock of
// the pin. A stream with only one legal value may be constant, and a clock
// acknowledge follows the other side.
class protocol_reset_checker extends protocol_checker #(protocol_reset_rule_e);
  `uvm_component_utils(protocol_reset_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function string rule_name(protocol_reset_rule_e rule);
    return rule.name();
  endfunction

  virtual function void check_reset_exit(protocol_pins_s now);
    layer_pins_s pins = now.fdi;
    `AGENT_CHECK_RULE(ProtocolResetControlLowOutOfReset,
                {pins.lp_state_req, pins.lp_linkerror, pins.lp_stallack,
                 pins.lp_rx_active_sts, pins.lp_cfg_vld, pins.lp_cfg_crd,
                 pins.lp_cfg} === '0,
                ("expected 0, actual request 0b%04b linkerror 0b%0b %s",
                 pins.lp_state_req, pins.lp_linkerror,
                 $sformatf("stallack 0b%0b rx_active 0b%0b cfg 0b%0b 0b%0b 0x%08h",
                           pins.lp_stallack, pins.lp_rx_active_sts,
                           pins.lp_cfg_vld, pins.lp_cfg_crd, pins.lp_cfg)))
  endfunction

  virtual function void check_transmit_reset_exit(protocol_pins_s now,
                                                  protocol_words_s words);
    `AGENT_CHECK_RULE(ProtocolResetWordLowOutOfReset,
                !now.fdi.lp_valid && !now.fdi.lp_irdy && words.fdi === '0,
                ("expected 0, actual lp_valid 0b%0b lp_irdy 0b%0b lp_data 0x%032h",
                 now.fdi.lp_valid, now.fdi.lp_irdy, words.fdi))
  endfunction
endclass
