// Covers which rules were evaluated
class sideband_rule_coverage extends uvm_component;
  uvm_analysis_imp #(sideband_packet_rule_e, sideband_rule_coverage) packet_imp;
  uvm_analysis_imp_link #(sideband_link_rule_e, sideband_rule_coverage)
      link_imp;

  `uvm_component_utils(sideband_rule_coverage)

  covergroup packet_rules with function sample(sideband_packet_rule_e rule);
    option.per_instance = 1;
    option.comment = "packet formats and parity";
    exercised: coverpoint rule {
      ignore_bins another_bus = {SidebandPacketAllowedOnFdi};
    }
  endgroup

  covergroup framing_rules with function sample(sideband_link_rule_e rule);
    option.per_instance = 1;
    option.comment = "framing on the wires";
    exercised: coverpoint rule {
      bins rules[] = {SidebandLinkWordLength, SidebandLinkGapLength, SidebandLinkLowWhenIdle};
    }
  endgroup

  covergroup exchange_rules with function sample(sideband_link_rule_e rule);
    option.per_instance = 1;
    option.comment = "open requests, credits and completions";
    exercised: coverpoint rule {
      bins rules[] = {SidebandLinkResponseHasRequest, SidebandLinkOneLinkRequestOpen,
                      SidebandLinkTagUnique,
                      SidebandLinkCompletionHasRequest, SidebandLinkCompletionEchoesRequest,
                      SidebandLinkCompletionFitsRequest, SidebandLinkRegisterCreditAvailable};
    }
  endgroup

  function new(string name, uvm_component parent);
    sideband_config cfg;
    super.new(name, parent);
    packet_imp = new("packet_imp", this);
    link_imp = new("link_imp", this);
    packet_rules = new();
    exchange_rules = new();

    // On a bus with whole packets there are no framing rules to cover
    if (uvm_config_db #(sideband_config)::get(parent, "", "cfg", cfg) &&
        cfg.transport == SidebandTransportSerial)
      framing_rules = new();
  endfunction

  virtual function void write(sideband_packet_rule_e rule);
    packet_rules.sample(rule);
  endfunction

  virtual function void write_link(sideband_link_rule_e rule);
    exchange_rules.sample(rule);
    if (framing_rules != null) framing_rules.sample(rule);
  endfunction
endclass
