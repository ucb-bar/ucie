// Checker of the capability logs with a planted fault. It reads a wrong value
// in them
class faulty_capability_checker extends capability_log_checker;
  local register_fault fault;

  `uvm_component_utils(faulty_capability_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(register_fault)::get(this, "", "fault", fault))
      `uvm_fatal("no_fault", "no register_fault named fault")
  endfunction

  virtual function void write_bus(register_bus_item item);
    link_register register = model.find(item.address);
    register_bus_item changed;
    if (!$cast(changed, item.clone())) `uvm_fatal("clone", "not an access")
    if (!item.is_write && item.is_denied === 0 && register != null &&
        logs.exists(register) && is_settled(register, item)) begin
      if (fault.kind == RegisterFaultHidesAdvertisement) begin
        changed.data = '0;
        fault.moments += (logs[register].logged & logs[register].known) != 0;
      end
      if (fault.kind == RegisterFaultInventsAdvertisement) begin
        changed.data = '1;
        fault.moments += logs[register].known != 0;
      end
    end
    super.write_bus(changed);
  endfunction
endclass
