// Complete PHY model. The rate and lock responses come from the PHY port
// agent
class phy_model extends uvm_component;
  phy_model_config cfg;
  virtual word_port_if word_port_vif;

  transmit_word_monitor transmit_monitor;
  phy_transmitter transmitter;
  phy_receiver receiver;

  `uvm_component_utils(phy_model)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(phy_model_config)::get(this, "", "cfg", cfg))
      `uvm_fatal("missing_test_config", "no phy_model_config named cfg")
    if (!uvm_config_db #(virtual word_port_if)::get(this, "", "vif", word_port_vif))
      `uvm_fatal("missing_interface", "no word_port_if named vif")
    transmit_monitor =
        transmit_word_monitor::type_id::create("transmit_monitor", this);
    transmitter = phy_transmitter::type_id::create("transmitter", this);
    receiver = phy_receiver::type_id::create("receiver", this);
    transmit_monitor.word_port_vif = word_port_vif;
    transmitter.cfg = cfg;
    receiver.cfg = cfg;
    receiver.word_port_vif = word_port_vif;
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    transmit_monitor.word_port.connect(transmitter.analysis_export);
  endfunction

  function realtime word_time();
    return WORD_UI * unit_interval_of(data_rate_e'(word_port_vif.rate));
  endfunction

  virtual task run_phase(uvm_phase phase);
    #(cfg.transmit_clock_phase * word_time() / phy_model_config::PHASE_STEPS);
    forever begin
      realtime half = word_time() / 2;
      word_port_vif.transmit_clock = 1;
      #(half);
      word_port_vif.transmit_clock = 0;
      #(half);
    end
  endtask
endclass
