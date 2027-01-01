// Publishes each access twice, at its request and at its response
class register_bus_monitor extends uvm_monitor;
  virtual register_bus_if register_bus_vif;
  uvm_analysis_port #(register_bus_item) request_port;
  uvm_analysis_port #(register_bus_item) access_port;

  `uvm_component_utils(register_bus_monitor)

  local register_bus_item pending_accesses[$];

  function new(string name, uvm_component parent);
    super.new(name, parent);
    request_port = new("request_port", this);
    access_port = new("access_port", this);
  endfunction

  virtual task run_phase(uvm_phase phase);
    forever begin
      @(register_bus_vif.monitor_cb);
      if (register_bus_vif.monitor_cb.reset !== 0) pending_accesses.delete();
      else begin
        if (register_bus_vif.monitor_cb.a_valid &&
            register_bus_vif.monitor_cb.a_ready)
          begin_access();
        if (register_bus_vif.monitor_cb.d_valid &&
            register_bus_vif.monitor_cb.d_ready)
          end_access();
      end
    end
  endtask

  local function void begin_access();
    register_bus_request_s request = register_bus_vif.monitor_cb.a;
    register_bus_item open;
    open = register_bus_item::type_id::create("open");
    open.is_write = request.opcode != RequestOpcodeRead;
    open.address = request.address;
    open.byte_enable = request.mask;
    open.data = request.data;
    open.start_time = $realtime;
    pending_accesses.push_back(open);
    request_port.write(open);
  endfunction

  local function void end_access();
    register_bus_response_s response = register_bus_vif.monitor_cb.d;
    response_opcode_e expected;
    register_bus_item open;
    if (pending_accesses.size() == 0) begin
      `uvm_error("register_bus", "expected no response, actual one")
      return;
    end
    open = pending_accesses.pop_front();
    expected = open.is_write ? ResponseOpcodeWriteDone : ResponseOpcodeReadData;
    if (response.opcode !== expected)
      `uvm_error("register_bus", $sformatf("expected response %0d, actual %0d",
                                           expected, response.opcode))
    open.is_denied = response.denied;
    if (!open.is_write) open.data = response.data;
    `uvm_info("access", open.convert2string(), UVM_HIGH)
    access_port.write(open);
  endfunction
endclass
