class adapter_register_monitor extends uvm_monitor;
  virtual adapter_register_if adapter_register_vif;
  uvm_analysis_port #(adapter_register_event) event_port;

  `uvm_component_utils(adapter_register_monitor)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    event_port = new("event_port", this);
  endfunction

  virtual task run_phase(uvm_phase phase);
    adapter_settings_s settings;
    adapter_reports_s reports;
    bit was_in_reset = 1;
    forever begin
      @(adapter_register_vif.monitor_cb);
      if (adapter_register_vif.monitor_cb.reset === 0 &&
          (was_in_reset || adapter_register_vif.monitor_cb.settings !== settings ||
           adapter_register_vif.monitor_cb.reports !== reports))
        publish(settings, reports, was_in_reset);
      settings = adapter_register_vif.monitor_cb.settings;
      reports = adapter_register_vif.monitor_cb.reports;
      was_in_reset = adapter_register_vif.monitor_cb.reset !== 0;
      if (was_in_reset) reports = '0;
    end
  endtask

  local function void publish(adapter_settings_s past_settings,
                              adapter_reports_s past_reports,
                              bit is_after_reset);
    adapter_register_event item = adapter_register_event::type_id::create(
        "item");
    item.is_after_reset = is_after_reset;
    item.past_settings = past_settings;
    item.settings = adapter_register_vif.monitor_cb.settings;
    item.past_reports = past_reports;
    item.reports = adapter_register_vif.monitor_cb.reports;
    `uvm_info("event", item.convert2string(), UVM_HIGH)
    event_port.write(item);
  endfunction
endclass
