typedef class rule_id_relay;

// Covers the requirements for which at least one check was evaluated
class rule_id_coverage extends uvm_component;
  `uvm_component_utils(rule_id_coverage)

  rule_id_relay #(layer_rule_e) shared_relay;
  rule_id_relay #(fdi_receiver_rule_e) receiver_relay;
  rule_id_relay #(fdi_format_rule_e) format_relay;
  rule_id_relay #(protocol_request_rule_e) request_relay;
  rule_id_relay #(protocol_error_rule_e) error_relay;
  rule_id_relay #(protocol_handshake_rule_e) handshake_relay;
  rule_id_relay #(protocol_report_rule_e) report_relay;
  rule_id_relay #(protocol_offer_rule_e) offer_relay;
  rule_id_relay #(protocol_reset_rule_e) reset_relay;
  rule_id_relay #(protocol_word_rule_e) word_relay;

  covergroup rules with function sample(rule_id_e id);
    option.per_instance = 1;
    option.comment = "every rule with a check, by its ID in the rule list";
    exercised: coverpoint id;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    rules = new();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    shared_relay =
        rule_id_relay #(layer_rule_e)::type_id::create("shared_relay", this);
    receiver_relay = rule_id_relay #(fdi_receiver_rule_e)::type_id::create(
        "receiver_relay", this);
    format_relay = rule_id_relay #(fdi_format_rule_e)::type_id::create(
        "format_relay", this);
    request_relay = rule_id_relay #(protocol_request_rule_e)::type_id::create(
        "request_relay", this);
    error_relay = rule_id_relay #(protocol_error_rule_e)::type_id::create(
        "error_relay", this);
    handshake_relay =
        rule_id_relay #(protocol_handshake_rule_e)::type_id::create(
            "handshake_relay", this);
    report_relay = rule_id_relay #(protocol_report_rule_e)::type_id::create(
        "report_relay", this);
    offer_relay = rule_id_relay #(protocol_offer_rule_e)::type_id::create(
        "offer_relay", this);
    reset_relay = rule_id_relay #(protocol_reset_rule_e)::type_id::create(
        "reset_relay", this);
    word_relay = rule_id_relay #(protocol_word_rule_e)::type_id::create(
        "word_relay", this);
    shared_relay.coverage = this;
    receiver_relay.coverage = this;
    format_relay.coverage = this;
    request_relay.coverage = this;
    error_relay.coverage = this;
    handshake_relay.coverage = this;
    report_relay.coverage = this;
    offer_relay.coverage = this;
    reset_relay.coverage = this;
    word_relay.coverage = this;
  endfunction

  function void note(string check);
    rule_ids_t ids = protocol_rule_table::find(check);
    foreach (ids[i]) rules.sample(ids[i]);
  endfunction
endclass
