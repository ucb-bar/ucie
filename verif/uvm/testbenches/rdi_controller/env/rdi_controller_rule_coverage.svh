// Covers which rules were evaluated. Rules on pins that the block doesn't have
// are excluded, as another testbench covers a design with them
class rdi_controller_rule_coverage extends uvm_component;
  uvm_analysis_imp_layer #(layer_rule_e, rdi_controller_rule_coverage)
      layer_imp;
  uvm_analysis_imp_receive #(rdi_receive_rule_e, rdi_controller_rule_coverage)
      receive_imp;
  uvm_analysis_imp_message #(rdi_message_rule_e, rdi_controller_rule_coverage)
      message_imp;
  uvm_analysis_imp_packet #(sideband_packet_rule_e,
                            rdi_controller_rule_coverage) packet_imp;
  uvm_analysis_imp_link #(sideband_link_rule_e, rdi_controller_rule_coverage)
      link_imp;
  uvm_analysis_imp_timeout #(timeout_report_rule_e,
                             rdi_controller_rule_coverage) timeout_imp;
  uvm_analysis_imp_outcome #(request_outcome_rule_e,
                             rdi_controller_rule_coverage) outcome_imp;
  uvm_analysis_imp_report #(phy_report_rule_e, rdi_controller_rule_coverage)
      report_imp;
  uvm_analysis_imp_cause #(linkerror_cause_e, rdi_controller_rule_coverage)
      cause_imp;

  `uvm_component_utils(rdi_controller_rule_coverage)

  covergroup layer_rules with function sample(layer_rule_e rule);
    option.per_instance = 1;
    option.comment = "states, stalls and clock handshakes";
    exercised: coverpoint rule {
      // L1 and L2 are never entered, as every PM request is refused
      ignore_bins no_power_management = {LayerPmRequested};
      ignore_bins no_data_pins = {
        LayerStallAcknowledgeAtFlitEnd, LayerFlitWithoutBubble, LayerNoDataInReset,
        LayerDataEndsWithActive, LayerNoRetimerCredit};
      ignore_bins no_report_pins = {
        LayerClockBeforeErrorReport, LayerTrainErrorHeldUntilReset, LayerMaxSpeedChangesOnlyInReset,
        LayerLinkWidthDefined};
      ignore_bins no_config_pins = {
        LayerWakeBeforeConfig, LayerClockBeforeConfig, LayerConfigPhasesConsecutive,
        LayerConfigCreditAvailable, LayerConfigCreditsWithinAdvertised,
        LayerConfigCreditsAllReturned};
    }
  endgroup

  covergroup receive_rules with function sample(rdi_receive_rule_e rule);
    option.per_instance = 1;
    option.comment = "RDI-PIN-06, pl_inband_pres";
    exercised: coverpoint rule {
      ignore_bins no_data_pins = {RdiReceiveValidOnlyInActive, RdiReceiveErrorOnlyInActive,
                                  RdiReceiveNoDataAfterErrorUntilRetrain};
    }
  endgroup

  covergroup message_rules with function sample(rdi_message_rule_e rule);
    option.per_instance = 1;
    option.comment = "bring-up, PM and announced changes";
    exercised: coverpoint rule;
  endgroup

  // Block sends only messages without data, and another module adds the
  // parity
  covergroup packet_rules with function sample(sideband_packet_rule_e rule);
    option.per_instance = 1;
    option.comment = "messages without data";
    exercised: coverpoint rule {
      bins rules[] = {SidebandPacketOpcodeDefined, SidebandPacketOpcodeSupported,
                      SidebandPacketReservedFieldsZero,
                      SidebandPacketSourceLegal, SidebandPacketDestinationLegal,
                      SidebandPacketMessageDefined,
                      SidebandPacketMessageSupported, SidebandPacketMessageInfoLegal};
    }
  endgroup

  covergroup link_rules with function sample(sideband_link_rule_e rule);
    option.per_instance = 1;
    option.comment = "RDI-MSG-01, one request at a time, responses in time";
    exercised: coverpoint rule {
      bins rules[] = {SidebandLinkResponseHasRequest, SidebandLinkOneLinkRequestOpen,
                      SidebandLinkResponseInTime};
    }
  endgroup

  covergroup timeout_rules with function sample(timeout_report_rule_e rule);
    option.per_instance = 1;
    option.comment = "timeouts reported to the error log";
    exercised: coverpoint rule;
  endgroup

  covergroup outcome_rules with function sample(request_outcome_rule_e rule);
    option.per_instance = 1;
    option.comment = "what becomes of a request that is overtaken";
    exercised: coverpoint rule;
  endgroup

  covergroup report_rules with function sample(phy_report_rule_e rule);
    option.per_instance = 1;
    option.comment = "reports to the rest of the PHY";
    exercised: coverpoint rule;
  endgroup

  covergroup cause_rules with function sample(linkerror_cause_e rule);
    option.per_instance = 1;
    option.comment = "each cause of LinkError in this die";
    exercised: coverpoint rule;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    cause_imp = new("cause_imp", this);
    cause_rules = new();
    layer_imp = new("layer_imp", this);
    receive_imp = new("receive_imp", this);
    message_imp = new("message_imp", this);
    packet_imp = new("packet_imp", this);
    link_imp = new("link_imp", this);
    layer_rules = new();
    receive_rules = new();
    message_rules = new();
    packet_rules = new();
    link_rules = new();
    timeout_imp = new("timeout_imp", this);
    timeout_rules = new();
    outcome_imp = new("outcome_imp", this);
    outcome_rules = new();
    report_imp = new("report_imp", this);
    report_rules = new();
  endfunction

  virtual function void write_layer(layer_rule_e rule);
    layer_rules.sample(rule);
  endfunction

  virtual function void write_receive(rdi_receive_rule_e rule);
    receive_rules.sample(rule);
  endfunction

  virtual function void write_message(rdi_message_rule_e rule);
    message_rules.sample(rule);
  endfunction

  virtual function void write_packet(sideband_packet_rule_e rule);
    packet_rules.sample(rule);
  endfunction

  virtual function void write_link(sideband_link_rule_e rule);
    link_rules.sample(rule);
  endfunction

  virtual function void write_timeout(timeout_report_rule_e rule);
    timeout_rules.sample(rule);
  endfunction

  virtual function void write_outcome(request_outcome_rule_e rule);
    outcome_rules.sample(rule);
  endfunction

  virtual function void write_report(phy_report_rule_e rule);
    report_rules.sample(rule);
  endfunction

  virtual function void write_cause(linkerror_cause_e rule);
    cause_rules.sample(rule);
  endfunction
endclass
