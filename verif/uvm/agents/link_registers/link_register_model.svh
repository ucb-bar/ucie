// All registers of the link. The spec leaves the start address of each block
// and the assignment of the locators to the implementation.
class link_register_model extends uvm_reg_block;
  localparam int unsigned WORD_BYTES = 4;
  localparam int unsigned BLOCK_BYTES = 'h1000;
  localparam int unsigned LOCATORS = 3;
  localparam int unsigned LOCATOR_LSB = 20;

  localparam bit [31:0] LOCATOR_LOW_START = 'h1C;
  localparam bit [31:0] LOCATOR_DISTANCE = 'h8;

  // Has to be set before build(). These are bus addresses, and the capability
  // of the link starts at 0. The first locator points to the D2D and PHY block.
  bit [ADDRESS_BITS-1:0] block_base[LOCATORS];
  register_block_e block[LOCATORS];
  bit [ADDRESS_BITS-1:0] mailbox_base;

  // Registers that tests and checkers access by name
  link_register link_capability;
  link_register link_control;
  link_register link_status;
  link_register notification_control;
  link_register mailbox_index_low;
  link_register mailbox_index_high;
  link_register mailbox_data_low;
  link_register mailbox_data_high;
  link_register mailbox_control;
  link_register uncorrectable_status;
  link_register uncorrectable_severity;
  link_register uncorrectable_mask;
  link_register correctable_mask;
  link_register correctable_status;
  link_register header_log_1_low;
  link_register header_log_1_high;
  link_register header_log_2;
  link_register testing_control;
  link_register advertised_adapter_low;
  link_register advertised_adapter_high;
  link_register finalized_adapter_low;
  link_register finalized_adapter_high;
  link_register phy_capability;
  link_register phy_control;
  link_register phy_status;
  link_register phy_log_0;
  link_register phy_log_1;
  link_register link_test_control;
  link_register link_test_status;

  `uvm_object_utils(link_register_model)

  function new(string name = "");
    super.new(name, UVM_NO_COVERAGE);
  endfunction

  virtual function void build();
    default_map = create_map("bus_map", 0, WORD_BYTES, UVM_LITTLE_ENDIAN);
    build_link_capability();
    build_locators();
    build_mailbox();
    build_adapter_errors();
    build_adapter_logs();
    build_phy_controls();
    build_phy_training();
    for (int unsigned i = 1; i < LOCATORS; i++) build_vendor_header(i);
    build_vendor_registers();
    finish();
  endfunction

  // Hook for a derived class that adds the registers of the vendor-defined
  // blocks of a design
  protected virtual function void build_vendor_registers();
  endfunction

  protected function link_register add_register(
      string name, bit [ADDRESS_BITS-1:0] address);
    link_register register =
        link_register::type_id::create(name, null, get_full_name());
    register.configure(this);
    default_map.add_reg(register, address, "RW");
    return register;
  endfunction

  local function void finish();
    uvm_reg registers[$];
    get_registers(registers);
    foreach (registers[i]) begin
      link_register register;
      if (!$cast(register, registers[i]))
        `uvm_fatal("cast", "not a link_register")
      register.add_reserved();
    end
    lock_model();
    find_safe_write_registers();
    advertised_adapter_low = find(block_base[0] + 'h54);
    advertised_adapter_high = find(block_base[0] + 'h58);
    finalized_adapter_low = find(block_base[0] + 'h5C);
    finalized_adapter_high = find(block_base[0] + 'h60);
  endfunction

  // Access policy of a field is available only after the model is locked
  local function void find_safe_write_registers();
    uvm_reg registers[$];
    get_registers(registers);
    foreach (registers[i]) begin
      link_register register;
      if (!$cast(register, registers[i])) continue;
      if (register.is_read_only()) register.is_harmless = 1;

      // Bit bash sequence of UVM looks for this entry
      if (!register.is_harmless)
        uvm_resource_db #(bit)::set({"REG::", register.get_full_name()},
                                    "NO_REG_BIT_BASH_TEST", 1);
    end
  endfunction

  // Returns null for an address without a register
  function link_register find(bit [ADDRESS_BITS-1:0] address);
    link_register register;
    uvm_reg found = default_map.get_reg_by_offset(address);
    if (found == null || !$cast(register, found)) return null;
    return register;
  endfunction

  // Returns a random register to read, or one that can be written without a
  // change of the link's behavior
  function link_register pick_register(bit is_for_write);
    link_register register;
    do begin
      uvm_reg registers[$];
      get_registers(registers);
      if (!$cast(register, registers[$urandom_range(registers.size() - 1)]))
        `uvm_fatal("cast", "not a link_register")
    end while (is_for_write && !register.is_harmless);
    return register;
  endfunction

  // Remote's address of a register. The capability is in configuration
  // space. For all other blocks the locator comes before the offset.
  function bit [23:0] sideband_address(bit [ADDRESS_BITS-1:0] address,
                                       output bit is_configuration);
    int unsigned locator = 0;
    is_configuration = address < block_base[0];
    if (is_configuration) return address;
    foreach (block_base[i]) if (address >= block_base[i]) locator = i;
    return locator << LOCATOR_LSB | (address - block_base[locator]);
  endfunction

  local function void build_link_capability();
    link_register header = add_register("extended_capability_header", 'h0);
    link_register vendor = add_register("vendor_header_1", 'h4);
    link_register descriptor = add_register("capability_descriptor", 'h8);
    header.add("capability_id",       0, 16, "RO", 'h0023);
    header.add("revision",           16,  4, "RO", 'h1);
    header.add("next_capability",    20, 12, "RO", 0, RegisterOwnerHardware);
    vendor.add("vendor_id",           0, 16, "RO", 'hD2DE);
    vendor.add("revision",           16,  4, "RO");
    vendor.add("length",             20, 12, "RO", 0, RegisterOwnerHardware);
    descriptor.add("capability_id",   0, 16, "RO");
    descriptor.add("locators",       16,  3, "RO", LOCATORS - 2);
    descriptor.add("has_mailbox",    19,  1, "RO", 1);
    link_capability = add_register("link_capability", 'hC);
    link_capability.add("raw_format", 0,  1, "RO", 1);

    // Link width and speed that a die supports are set by its own firmware
    link_capability.add("width",      1,  3, "RW", 0, RegisterOwnerBuild);
    link_capability.add("speed",      4,  4, "RW", 0, RegisterOwnerBuild);
    link_capability.add("formats",    9, 11, "RO", 0, RegisterOwnerBuild);
    link_capability.add("is_x32_advanced", 20, 1, "RW", 0, RegisterOwnerBuild);
    link_capability.add("has_x32_in_x64",  21, 1, "RO", 0, RegisterOwnerBuild);
    if (verif_cfg_pkg::N_LANES == 8)
      link_capability.add("is_x8_standard", 22, 1, "RO", 1);
    else
      link_capability.add("is_x8_standard", 22, 1, "RW", 0, RegisterOwnerBuild);
    link_capability.add("sideband",  23,  3, "RO", 0, RegisterOwnerBuild);
    link_capability.is_harmless = 1;

    // "HWInit" is not an RW field. Its value "could be configured by
    // package-level strap or device/system firmware", and only the hardware
    // sets it again.
    link_capability.sticky = '1;
    build_link_control();
    build_link_status();
    build_notifications();
  endfunction

  // Most bits are initialized from the capability, which the build sets
  local function void build_link_control();
    link_control = add_register("link_control", 'h10);
    link_control.add("raw_format_enable", 0,  1, "RW");
    link_control.add("multi_protocol",    1,  1, "RW", 0, RegisterOwnerHardware);
    link_control.add("target_width",      2,  4, "RW", 0, RegisterOwnerHardware);
    link_control.add("target_speed",      6,  4, "RW", 0, RegisterOwnerHardware);
    link_control.add("start_training",   10,  1, "RW", 0, RegisterOwnerHardware);
    link_control.add("retrain",          11,  1, "RW", 0, RegisterOwnerHardware);
    link_control.add("unused",           12,  1, "RW", 0, RegisterOwnerHardware);
    link_control.add("other_formats",    13, 11, "RW", 0, RegisterOwnerHardware);
  endfunction

  local function void build_link_status();
    link_status = add_register("link_status", 'h14);
    link_status.add("state",                 0,  4, "RO", 0, RegisterOwnerHardware);
    link_status.add("width_speed_and_link",  7, 10, "RO", 0, RegisterOwnerHardware);
    link_status.add("changes_and_errors",   17,  5, "W1C", 0, RegisterOwnerHardware);
    link_status.add("negotiated",           22,  7, "RO", 0, RegisterOwnerHardware);
  endfunction

  // Both notification controls share a word
  local function void build_notifications();
    link_register notifications = add_register("notification_control", 'h18);
    notification_control = notifications;
    notifications.add("link_events",      0, 2, "RW");
    notifications.add("event_number",    11, 5, "RO", 0, RegisterOwnerBuild);
    notifications.add("errors",          16, 6, "RW");
    notifications.add("error_number",    27, 5, "RO", 0, RegisterOwnerBuild);
    notifications.is_harmless = 1;
  endfunction

  local function void build_locators();
    for (int unsigned i = 0; i < LOCATORS; i++) begin
      bit [31:0] offset = LOCATOR_LOW_START + i * LOCATOR_DISTANCE;
      link_register low = add_register($sformatf("locator_%0d_low", i), offset);
      link_register high = add_register($sformatf("locator_%0d_high", i),
                                        offset + WORD_BYTES);
      low.add("base_address_register", 0, 3, "RO");
      low.add("identifier", 3, 4, "RO", block[i]);
      low.add("offset", 12, 20, "RO", block_base[i] / BLOCK_BYTES);
      high.add("offset", 0, 32, "RO");
    end
  endfunction

  local function void build_mailbox();
    bit [ADDRESS_BITS-1:0] base = mailbox_base;
    link_register requester = add_register("requester_id", base + 'h14);
    mailbox_index_low = add_register("mailbox_index_low", base);
    mailbox_index_low.add("opcode",        0,  5, "RW", 'b00100);
    mailbox_index_low.add("byte_enable",   5,  8, "RW", 'hF);
    mailbox_index_low.add("address",      13, 19, "RW");
    mailbox_index_low.is_harmless = 1;
    mailbox_index_high = add_register("mailbox_index_high", base + 'h4);
    mailbox_index_high.add("address",      0,  5, "RW");
    mailbox_index_high.is_harmless = 1;
    mailbox_data_low = add_register("mailbox_data_low", base + 'h8);
    mailbox_data_low.add("data",           0, 32, "RW", 0, RegisterOwnerHardware);
    mailbox_data_high = add_register("mailbox_data_high", base + 'hC);
    mailbox_data_high.add("data",          0, 32, "RW", 0, RegisterOwnerHardware);
    mailbox_control = add_register("mailbox_control", base + 'h10);
    mailbox_control.add("trigger",         0,  1, "RW", 0, RegisterOwnerHardware);
    mailbox_control.add("status",          8,  2, "W1C", 0, RegisterOwnerHardware);
    requester.add("requester_id",          0, 24, "RW");
    requester.is_harmless = 1;
  endfunction

  local function void build_adapter_errors();
    bit [ADDRESS_BITS-1:0] base = block_base[0];
    link_register register = add_register("block_header_0", base);
    register.add("vendor_id",              0, 16, "RO", 'hD2DE);
    register.add("block",                 16, 16, "RO");
    register = add_register("block_header_1", base + 'h4);
    register.add("version",                0,  4, "RO");
    register = add_register("block_header_2", base + 'h8);
    register.add("length",                 0, 32, "RO", 'h2000);
    register = add_register("block_header_3", base + 'hC);
    uncorrectable_status = add_register("uncorrectable_status", base + 'h10);
    uncorrectable_status.add("errors",     0,  6, "W1C", 0, RegisterOwnerHardware);
    uncorrectable_mask = add_register("uncorrectable_mask", base + 'h14);
    uncorrectable_mask.add("masks",        0,  6, "RW", 'h3F);
    uncorrectable_mask.is_harmless = 1;
    uncorrectable_mask.sticky = '1;
    uncorrectable_severity = add_register("uncorrectable_severity",
                                          base + 'h18);
    uncorrectable_severity.add("severities", 0, 6, "RW", 'h2F);
    uncorrectable_severity.is_harmless = 1;
    uncorrectable_severity.sticky = '1;
    correctable_status = add_register("correctable_status", base + 'h1C);
    correctable_status.add("errors",       0,  5, "W1C", 0, RegisterOwnerHardware);
    correctable_mask = add_register("correctable_mask", base + 'h20);
    correctable_mask.add("masks",          0,  5, "RW", 'h1F);
    correctable_mask.is_harmless = 1;
    correctable_mask.sticky = '1;
    header_log_1_low = add_register("header_log_1_low", base + 'h24);
    header_log_1_low.add("header",         0, 32, "RO", 0, RegisterOwnerHardware);
    header_log_1_high = add_register("header_log_1_high", base + 'h28);
    header_log_1_high.add("header",        0, 32, "RO", 0, RegisterOwnerHardware);
    header_log_2 = add_register("header_log_2", base + 'h2C);
    header_log_2.add("first_errors",       0, 11, "RO", 0, RegisterOwnerHardware);
    header_log_2.add("formats",           13, 10, "RO", 0, RegisterOwnerHardware);
    testing_control = add_register("testing_control", base + 'h30);
    testing_control.add("access_threshold", 0, 4, "RW", 'h4);
    testing_control.add("runtime_testing",  4, 2, "RW");
    testing_control.add("runtime_inserts",  6, 3, "RW");
    testing_control.add("parity_refused",   9, 1, "W1C");
    testing_control.add("crc_injection",   13, 2, "RW");
    testing_control.add("crc_count",       15, 2, "RW");
    testing_control.add("crc_is_injected", 17, 1, "RO");
  endfunction

  // Each log has two words. The logs for additional modules, for CXL and for a
  // second protocol never receive an entry in this design.
  local function void build_adapter_logs();
    bit [ADDRESS_BITS-1:0] base = block_base[0];
    add_log("parity_log_0", base + 'h34);
    add_log("parity_log_1", base + 'h3C);
    add_log("parity_log_2", base + 'h44);
    add_log("parity_log_3", base + 'h4C);
    add_log("advertised_adapter", base + 'h54, RegisterOwnerHardware);
    add_log("finalized_adapter", base + 'h5C, RegisterOwnerHardware);
    add_log("advertised_cxl", base + 'h64);
    add_log("finalized_cxl", base + 'h6C);
    add_log("advertised_multi_protocol", base + 'h78);
    add_log("finalized_multi_protocol", base + 'h80);
    add_log("advertised_cxl_stack_1", base + 'h88);
    add_log("finalized_cxl_stack_1", base + 'h90);
  endfunction

  local function void add_log(
      string name, bit [ADDRESS_BITS-1:0] address,
      register_owner_e owner = RegisterOwnerSoftware);
    link_register low = add_register({name, "_low"}, address);
    link_register high = add_register({name, "_high"}, address + WORD_BYTES);
    low.add("bits", 0, 32, "W1C", 0, owner);
    high.add("bits", 0, 32, "W1C", 0, owner);
  endfunction

  // PHY registers use the second half of the block
  local function void build_phy_controls();
    bit [ADDRESS_BITS-1:0] base = block_base[0] + BLOCK_BYTES;
    link_register capability = add_register("phy_capability", base);
    link_register control = add_register("phy_control", base + 'h4);
    link_register status = add_register("phy_status", base + 'h8);
    link_register debug = add_register("phy_initialization", base + 'hC);
    link_register no_capability =
        add_register("phy_extended_capabilities", base + 'h200);
    phy_capability = capability;
    phy_control = control;
    phy_status = status;
    capability.add("termination",     3,  1, "RO", 0, RegisterOwnerBuild);
    capability.add("equalizer",       4,  1, "RO", 0, RegisterOwnerBuild);
    capability.add("voltage_swing",   5,  5, "RO", 0, RegisterOwnerBuild);
    capability.add("clock_mode",     11,  2, "RO", 0, RegisterOwnerBuild);
    capability.add("clock_phase",    13,  2, "RO", 0, RegisterOwnerBuild);
    capability.add("is_standard_package", 15, 1, "RO", 1);
    capability.add("tightly_coupled", 16, 1, "RO", 0, RegisterOwnerBuild);
    capability.add("recalibration",  17,  1, "RO", 0, RegisterOwnerBuild);

    // Reflects the PHY's own register
    capability.sticky = '1;
    control.add("termination",        3,  1, "RW", 0, RegisterOwnerBuild);
    control.add("equalizer",          4,  1, "RW");
    control.add("clock_mode",         5,  1, "RW", 0, RegisterOwnerBuild);
    control.add("clock_phase",        6,  1, "RW");

    // Bit 7 is only defined for Advanced Packages, and this is a Standard
    // Package
    // "For a x8 Standard Package Module, this bit is reserved."
    if (verif_cfg_pkg::N_LANES != 8) control.add("forced_x8", 8, 1, "RW");
    control.add("forced_correction",  9,  7, "RW");
    control.add("forced_preset",     16,  5, "RW");
    control.add("recalibration",     21,  1, "RW");
    control.is_harmless = 1;
    status.add("status",              3, 16, "RO", 0, RegisterOwnerHardware);
    debug.add("initialization",       0,  3, "RW");

    // Without the compliance test block this bit may be hardwired to 0. This
    // design accepts the write and reads 0 again.
    debug.add("resume",               5,  1, "RW", 0, RegisterOwnerHardware);
  endfunction

  // Only the copy for the first module always exists
  local function void build_phy_training();
    bit [ADDRESS_BITS-1:0] base = block_base[0] + BLOCK_BYTES;
    link_register register = add_register("training_setup_1", base + 'h10);
    register.add("data_pattern",      0,  3, "RW");
    register.add("valid_pattern",     3,  3, "RW");
    register.add("clock_phase",       6,  4, "RW");
    register.add("is_burst",         10,  1, "RW");
    register.add("burst_count",      11, 16, "RW", 'h4);
    register.is_harmless = 1;
    register = add_register("training_setup_2", base + 'h20);
    register.add("idle_count",        0, 16, "RW", 'h4);
    register.add("iterations",       16, 16, "RW", 'h4);
    register.is_harmless = 1;
    register = add_register("training_setup_3_low", base + 'h30);
    register.add("lane_mask",         0, 32, "RW");
    register.is_harmless = 1;
    register = add_register("training_setup_3_high", base + 'h34);
    register.add("lane_mask",         0, 32, "RW");
    register.is_harmless = 1;
    register = add_register("training_setup_4", base + 'h50);
    register.add("repair_lane_mask",  0,  4, "RW");
    register.add("lane_threshold",    4, 12, "RW");
    register.add("sum_threshold",    16, 16, "RW");
    register.is_harmless = 1;

    // PHY also writes this register
    register = add_register("lane_map", base + 'h60);
    register.add("operational",       0, 16, "RW", 0, RegisterOwnerHardware);
    register.add("other_packages",   16, 16, "RW", 0, RegisterOwnerHardware);

    // These Lanes don't exist on this package
    register = add_register("lane_map_high", base + 'h64);
    register.add("other_packages",    0, 32, "RW", 0, RegisterOwnerHardware);
    register.is_harmless = 1;
    register = add_register("phy_error_log_0", base + 'h80);
    register.add("states",            0, 32, "RO", 0, RegisterOwnerHardware);
    phy_log_0 = register;
    register = add_register("phy_error_log_1", base + 'h90);
    register.add("state",             0,  8, "RO", 0, RegisterOwnerHardware);
    register.add("errors",            8,  4, "W1C", 0, RegisterOwnerHardware);
    phy_log_1 = register;
    build_link_test(base + 'h100);
    build_clock_repair(base + 'h134);
  endfunction

  // This package has no spare Lanes for the clock, Track and Valid, so all ones
  // mean that nothing was repaired
  local function void build_clock_repair(bit [ADDRESS_BITS-1:0] address);
    link_register register = add_register("clock_repair", address);
    register.add("sent_clock",        0,  4, "RO", 'hF);
    register.add("received_clock",    4,  4, "RO", 'hF);
    register.add("sent_valid",        8,  2, "RO", 'h3);
    register.add("received_valid",   10,  2, "RO", 'h3);
    register.add("sent_sideband",    16,  4, "RO", 0, RegisterOwnerHardware);
    register.add("received_sideband", 20, 4, "RO", 0, RegisterOwnerHardware);
  endfunction

  // Fields for additional modules are reserved here
  local function void build_link_test(bit [ADDRESS_BITS-1:0] base);
    link_test_control = add_register("link_test_control", base);
    link_test_control.add("no_longer_used", 0, 2, "RO");
    link_test_control.add("applies_repair", 2, 1, "RW");
    link_test_control.add("start",          6, 1, "RW", 0, RegisterOwnerHardware);
    link_test_control.add("injects_fault",  7, 1, "RW");
    link_test_control.add("repaired_lane",  8, 7, "RW");
    void'(add_register("link_test_control_high", base + WORD_BYTES));
    link_test_status = add_register("link_test_status", base + 'h8);
    link_test_status.add("busy",            0, 1, "RO", 0, RegisterOwnerHardware);
  endfunction

  // The rest of these blocks is vendor-defined
  local function void build_vendor_header(int unsigned locator);
    bit [ADDRESS_BITS-1:0] base = block_base[locator];
    link_register register =
        add_register($sformatf("vendor_block_%0d", locator), base);
    register.add("vendor_id",         0, 16, "RO", 0, RegisterOwnerHardware);
    register.add("block",            16, 16, "RO", block[locator]);
  endfunction
endclass
