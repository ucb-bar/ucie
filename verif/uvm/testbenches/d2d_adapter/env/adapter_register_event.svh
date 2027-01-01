// Pins between the Adapter and its registers, published on every change
class adapter_register_event extends uvm_sequence_item;
  adapter_settings_s past_settings;
  adapter_settings_s settings;
  adapter_reports_s  past_reports;
  adapter_reports_s  reports;

  // First event after a reset that also reset the registers
  bit is_after_reset;

  `uvm_object_utils(adapter_register_event)

  function new(string name = "");
    super.new(name);
  endfunction

  function bit is_exchange_passed();
    return reports.exchange_passed && !past_reports.exchange_passed;
  endfunction

  function bit is_exchange_invalid();
    return reports.exchange_invalid && !past_reports.exchange_invalid;
  endfunction

  function bit is_timeout();
    return reports.timeout_valid && !past_reports.timeout_valid;
  endfunction

  function bit is_time_changed();
    return settings.timeout_cycles != past_settings.timeout_cycles;
  endfunction

  // 0 disables the timeout, so it counts as the longest time
  function bit is_time_extended();
    return is_time_changed() && past_settings.timeout_cycles != 0 &&
           (settings.timeout_cycles == 0 ||
            settings.timeout_cycles > past_settings.timeout_cycles);
  endfunction

  virtual function string convert2string();
    return $sformatf("settings %p, reports %p", settings, reports);
  endfunction
endclass
