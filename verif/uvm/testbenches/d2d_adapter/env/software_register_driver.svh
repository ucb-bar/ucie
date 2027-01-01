// Models software for a design that contains the register block. Settings that
// the pins can't drive any more are written over the register bus. The pins of
// this design are only outputs that show the register values
class software_register_driver extends adapter_register_driver;
  uvm_sequencer #(register_bus_item) bus_sequencer;

  // Set by a test that reads the defaults first
  bit holds_settings;

  // Changes that a test has requested since, in order. Each one is a write
  local register_access_sequence waiting_writes[$];

  // Set while one of these writes is running
  local bit is_changing;
  local adapter_settings_s settings_before;

  // Allows one change of Link Control at a time, as each is a read and a write
  local semaphore link_control_key;

  `uvm_component_utils(software_register_driver)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    link_control_key = new(1);
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      super.run_phase(phase);
      keep_settings();
      write_changes();
    join
  endtask

  virtual function void set_timeout(bit [TIMEOUT_BITS-1:0] clocks);
    waiting_writes.push_back(make_write(ADAPTER_TIMING, clocks));
  endfunction

  virtual function void set_threshold(bit [3:0] threshold);
    waiting_writes.push_back(make_write(TESTING_CONTROL, threshold));
  endfunction

  // Register takes the new value at some clock of the write. So the
  // checkers get the lower of both values until the write has ended, which only
  // weakens rules for "not early". A reset ends the write as well, and
  // keep_settings() then writes the new value again
  local task write_changes();
    forever begin
      register_access_sequence change;
      wait (waiting_writes.size() != 0);
      change = waiting_writes.pop_front();
      settings_before = super.standing_settings();
      is_changing = 1;
      if (change.address == ADAPTER_TIMING)
        super.set_timeout(change.data[TIMEOUT_BITS-1:0]);
      else super.set_threshold(change.data[3:0]);
      situation_log::note("setting_written_in_traffic");
      change.start(bus_sequencer);
      is_changing = 0;
      show_settings();
    end
  endtask

  protected virtual function adapter_settings_s standing_settings();
    adapter_settings_s settings = super.standing_settings();
    if (is_changing) begin
      settings.timeout_cycles = shorter_time(settings.timeout_cycles,
                                             settings_before.timeout_cycles);
      if (settings_before.access_threshold < settings.access_threshold)
        settings.access_threshold = settings_before.access_threshold;
    end
    return settings;
  endfunction

  // Time of 0 means no limit
  local function bit [TIMEOUT_BITS-1:0] shorter_time(
      bit [TIMEOUT_BITS-1:0] first, bit [TIMEOUT_BITS-1:0] second);
    if (first == 0) return second;
    if (second == 0) return first;
    return first < second ? first : second;
  endfunction

  // Reset restores the defaults, so software writes its settings again
  local task keep_settings();
    forever begin
      bit written = raw_format_enable;
      do @(adapter_register_vif.driver_cb);
      while (adapter_register_vif.driver_cb.reset !== 0 || holds_settings);
      write_settings();
      while (adapter_register_vif.driver_cb.reset === 0 && written == raw_format_enable)
        @(adapter_register_vif.driver_cb);
    end
  endtask

  protected virtual task perform(adapter_register_item item);
    case (item.operation)
      AdapterRegisterOperationRetrain: begin
        fork
          super.perform(item);
          set_link_control(RETRAIN_LINK, 1);
        join
      end

      // Link reset restores the defaults of the registers
      AdapterRegisterOperationLinkReset: begin
        super.perform(item);
        write_settings();
      end
      default: super.perform(item);
    endcase
  endtask

  local task write_settings();
    set_link_control(RAW_FORMAT_ENABLE, raw_format_enable);
    write_register(TESTING_CONTROL, access_threshold);
    write_register(ADAPTER_TIMING, timeout_cycles);
  endtask

  local task write_register(bit [ADDRESS_BITS-1:0] address, bit [31:0] data);
    register_access_sequence access = make_write(address, data);
    access.start(bus_sequencer);
  endtask

  local function register_access_sequence make_write(
      bit [ADDRESS_BITS-1:0] address, bit [31:0] data);
    register_access_sequence access =
        register_access_sequence::type_id::create("access");
    access.is_write = 1;
    access.address = address;
    access.data = data;
    return access;
  endfunction

  local task set_link_control(int unsigned index, bit value);
    register_access_sequence access =
        register_access_sequence::type_id::create("access");
    link_control_key.get();
    access.address = LINK_CONTROL;
    access.start(bus_sequencer);
    access.data[index] = value;
    access.is_write = 1;
    access.start(bus_sequencer);
    if (access.is_denied && adapter_register_vif.driver_cb.reset === 0)
      `uvm_error("link_control", "expected the write done, actual denied")
    link_control_key.put();
  endtask
endclass
