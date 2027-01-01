// Agent for the pins of the mailbox beside the Adapter
class mailbox_agent extends uvm_agent;
  uvm_sequencer #(mailbox_access) sequencer;
  mailbox_driver driver;
  mailbox_monitor monitor;

  `uvm_component_utils(mailbox_agent)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    virtual mailbox_if mailbox_vif;
    super.build_phase(phase);
    if (!uvm_config_db #(virtual mailbox_if)::get(this, "", "vif", mailbox_vif))
      `uvm_fatal("no_interface", "no mailbox_if named vif")
    monitor = mailbox_monitor::type_id::create("monitor", this);
    monitor.mailbox_vif = mailbox_vif;
    if (get_is_active() == UVM_PASSIVE) return;
    sequencer =
        uvm_sequencer #(mailbox_access)::type_id::create("sequencer", this);
    driver = mailbox_driver::type_id::create("driver", this);
    driver.mailbox_vif = mailbox_vif;
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    if (driver != null)
      driver.seq_item_port.connect(sequencer.seq_item_export);
  endfunction
endclass
