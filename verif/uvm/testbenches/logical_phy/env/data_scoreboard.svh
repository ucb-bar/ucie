`uvm_analysis_imp_decl(_adapter)
`uvm_analysis_imp_decl(_remote_sent)
`uvm_analysis_imp_decl(_remote_received)

// Compares the data of both directions between the local Adapter and the
// remote's bumps
class data_scoreboard extends uvm_component;
  uvm_analysis_imp_adapter #(layer_flit, data_scoreboard) adapter_imp;
  uvm_analysis_imp_remote_sent #(data_group, data_scoreboard) sent_imp;
  uvm_analysis_imp_remote_received #(data_group, data_scoreboard) received_imp;

  byte_stream_checker to_remote;
  byte_stream_checker from_remote;

  `uvm_component_utils(data_scoreboard)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    adapter_imp = new("adapter_imp", this);
    sent_imp = new("sent_imp", this);
    received_imp = new("received_imp", this);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    to_remote = byte_stream_checker::type_id::create("to_remote", this);
    from_remote = byte_stream_checker::type_id::create("from_remote", this);
    to_remote.rule_id = "data_to_remote";
    from_remote.rule_id = "data_from_remote";
  endfunction

  virtual function void write_adapter(layer_flit t);
    byte unsigned bytes[$];
    if (t.has_error) return;
    foreach (t.data[i]) bytes.push_back(t.data[i]);
    if (t.direction == LayerDirectionDownward) to_remote.add_expected(bytes);
    else from_remote.add_actual(bytes);
  endfunction

  virtual function void write_remote_sent(data_group t);
    from_remote.add_expected(t.bytes);
  endfunction

  virtual function void write_remote_received(data_group t);
    if (t.is_misframed)
      `uvm_error("valid_frame", "expected four UI high and four low")
    to_remote.add_actual(t.bytes);
  endfunction

  function bit is_empty();
    return to_remote.is_empty() && from_remote.is_empty();
  endfunction
endclass
