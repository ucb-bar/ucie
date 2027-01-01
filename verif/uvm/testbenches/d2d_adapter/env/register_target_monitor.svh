// Pairs each request with its answer. The registers accept one at a time
class register_target_monitor extends uvm_monitor;
  virtual register_target_if register_target_vif;
  uvm_analysis_port #(register_target_access) access_port;

  `uvm_component_utils(register_target_monitor)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    access_port = new("access_port", this);
  endfunction

  virtual task run_phase(uvm_phase phase);
    register_target_access access;
    forever begin
      @(register_target_vif.monitor_cb);
      if (register_target_vif.monitor_cb.reset !== 0) access = null;
      else begin
        if (access != null && register_target_vif.monitor_cb.response_valid === 1 &&
            register_target_vif.monitor_cb.response_ready === 1) begin
          access.response = register_target_vif.monitor_cb.response;
          `uvm_info("access", access.convert2string(), UVM_HIGH)
          access_port.write(access);
          access = null;
        end
        if (register_target_vif.monitor_cb.request_valid === 1 &&
            register_target_vif.monitor_cb.request_ready === 1) begin
          access = register_target_access::type_id::create("access");
          access.request = register_target_vif.monitor_cb.request;
        end
      end
    end
  endtask
endclass
