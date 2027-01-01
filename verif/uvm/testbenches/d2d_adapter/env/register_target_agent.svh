// Models the registers at the end of every register access, for a design
// without registers
class register_target_agent extends uvm_agent;
  register_target_driver driver;
  register_target_monitor monitor;
  uvm_analysis_port #(register_target_access) access_port;

  `uvm_component_utils(register_target_agent)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    access_port = new("access_port", this);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    virtual register_target_if register_target_vif;
    super.build_phase(phase);
    if (!uvm_config_db #(virtual register_target_if)::get(
            this, "", "vif", register_target_vif))
      `uvm_fatal("no_interface", "no register_target_if named vif")
    monitor = register_target_monitor::type_id::create("monitor", this);
    monitor.register_target_vif = register_target_vif;
    if (get_is_active() == UVM_PASSIVE) return;
    driver = register_target_driver::type_id::create("driver", this);
    driver.register_target_vif = register_target_vif;
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    monitor.access_port.connect(access_port);
  endfunction
endclass
