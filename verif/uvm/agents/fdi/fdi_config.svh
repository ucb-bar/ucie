// Settings of all layer agents, with the defaults for FDI
class fdi_config extends layer_config;
  `uvm_object_utils(fdi_config)

  function new(string name = "");
    super.new(name);
    config_location = SidebandLocationFdi;
    linkerror_pulse_percent = 30;
  endfunction

  virtual function void vary_habits(bit may_be_slow = 1);
    super.vary_habits(may_be_slow);
    linkerror_pulse_percent = $urandom_range(100);
  endfunction
endclass
