// Sends and monitors whole words at the controller of one die
class word_agent extends uvm_agent;
  virtual word_if            word_vif;
  uvm_sequencer #(word_item) sequencer;
  word_driver                driver;
  word_monitor               monitor;

  `uvm_component_utils(word_agent)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual word_if)::get(this, "", "vif", word_vif))
      `uvm_fatal("no_vif", "no word pins for this agent")
    sequencer        = uvm_sequencer#(word_item)::type_id::create("sequencer", this);
    driver           = word_driver::type_id::create("driver", this);
    monitor          = word_monitor::type_id::create("monitor", this);
    driver.word_vif  = word_vif;
    monitor.word_vif = word_vif;
  endfunction

  function void connect_phase(uvm_phase phase);
    driver.seq_item_port.connect(sequencer.seq_item_export);
  endfunction

  // Selects whether the controller takes the agent's words or those of the
  // design
  function void take_over(bit enable);
    word_vif.driving = enable;
  endfunction
endclass
