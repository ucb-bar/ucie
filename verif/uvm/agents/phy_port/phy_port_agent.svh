// Monitors the PHY pins of one die, and drives the responses if the testbench
// replaces the PHY
class phy_port_agent extends uvm_agent;
  phy_port_cfg                     cfg;
  phy_port_monitor                 monitor;
  phy_port_driver                  driver;
  uvm_sequencer #(phy_answer_item) sequencer;

  `uvm_component_utils(phy_port_agent)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(phy_port_cfg)::get(this, "", "cfg", cfg))
      `uvm_fatal("missing_config_object", "no phy_port_cfg for this agent")
    monitor     = phy_port_monitor::type_id::create("monitor", this);
    monitor.cfg = cfg;
    if (!cfg.answers) return;
    driver      = phy_port_driver::type_id::create("driver", this);
    driver.cfg  = cfg;
    sequencer   = uvm_sequencer#(phy_answer_item)::type_id::create("sequencer",
                                                                   this);
  endfunction

  function void connect_phase(uvm_phase phase);
    if (cfg.answers)
      driver.seq_item_port.connect(sequencer.seq_item_export);
  endfunction

  task run_phase(uvm_phase phase);
    phy_answers_seq answers;
    if (!cfg.answers) return;
    answers     = phy_answers_seq::type_id::create("answers");
    answers.cfg = cfg;
    answers.start(sequencer);
  endtask
endclass
