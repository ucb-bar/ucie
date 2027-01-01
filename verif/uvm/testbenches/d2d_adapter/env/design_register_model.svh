// Link registers of the spec with the ones that this design adds
class design_register_model extends link_register_model;
  // Set by the build, in clocks. Must be set before build()
  int unsigned timeout_default;

  link_register adapter_timing;
  link_register sideband_faults;
  link_register part_capability;

  `uvm_object_utils(design_register_model)

  function new(string name = "");
    super.new(name);
  endfunction

  protected virtual function void build_vendor_registers();
    adapter_timing = add_register("adapter_timing", ADAPTER_TIMING);
    adapter_timing.add("timeout_cycles", 0, TIMEOUT_BITS, "RW",
                       timeout_default);
    adapter_timing.sticky = '1;
    sideband_faults = add_register("sideband_faults", SIDEBAND_FAULT_REGISTER);
    sideband_faults.add("seen", 0, SIDEBAND_FAULTS, "RO");
    sideband_faults.is_harmless = 1;
    sideband_faults.sticky = '1;
    part_capability = add_register("part_capability", PART_CAPABILITY);
    part_capability.add("termination",   3, 1, "RW", RATES_TERMINATED != 0);
    part_capability.add("equalizer",     4, 1, "RW", 0, RegisterOwnerBuild);
    part_capability.add("voltage_swing", 5, 5, "RW", 0, RegisterOwnerBuild);
    part_capability.add("clock_mode",   11, 2, "RW", 0, RegisterOwnerBuild);
    part_capability.add("clock_phase",  13, 2, "RW", 0, RegisterOwnerBuild);
    part_capability.add("recalibration", 17, 1, "RW", 0, RegisterOwnerBuild);
    part_capability.is_harmless = 1;
    part_capability.sticky = '1;
  endfunction
endclass
