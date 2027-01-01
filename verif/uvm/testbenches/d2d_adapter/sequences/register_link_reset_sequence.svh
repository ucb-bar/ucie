// Software resets the link with every setting changed and every log filled, and
// writes some of them again while it holds the reset. Fields that aren't sticky
// have to be at their default after it, and the others unchanged
class register_link_reset_sequence extends register_base_sequence;
  localparam int unsigned ROUNDS = 5;
  localparam int unsigned WRITES_IN_RESET = 6;
  localparam int unsigned HELD_LEAST = 2;
  localparam int unsigned HELD_MOST = 400;

  // For the read of the training flags to start in the reset
  localparam int unsigned FLAG_CLOCKS_IN_RESET = 2;

  // After the settings that the testbench writes again automatically
  localparam int unsigned CLOCKS_AFTER = 100;

  // Longer than any of the checkers waits for a bit
  localparam int unsigned SETTLED_CLOCKS = 150;

  virtual phy_setting_if phy_setting_vif;

  local link_register choices[$];
  local bit is_held;

  `uvm_object_utils(register_link_reset_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  static function void expect_each();
    situation_log::expect_one("link_reset_with_change_logged");
    situation_log::expect_one("link_reset_with_error_logged");
    situation_log::expect_one("link_reset_with_repair_waiting");
    situation_log::expect_one("VendorEventWrittenInLinkReset");
  endfunction

  virtual task body();
    find_choices();
    repeat (ROUNDS) begin
      settle();
      foreach (choices[i]) write_choice(choices[i]);
      phy_setting_vif.report_lanes($urandom());
      take_link_down();
      settle();
      fill_logs();
      look();
      note_logs();
      fork
        hold_reset();
        begin
          word_t flags;
          wait (is_held);
          wait_clocks(FLAG_CLOCKS_IN_RESET);
          access(0, SHOWN_WORDS[ShownWordTrainStatus], flags);
          repeat (WRITES_IN_RESET) if (is_held) write_in_reset();
          look();
        end
      join
      wait_clocks(CLOCKS_AFTER);
      look();
      settle();
      look();
    end
  endtask

  // These may hold any value on a running link
  local function void find_choices();
    uvm_reg registers[$];
    model.get_registers(registers);
    foreach (registers[i]) begin
      link_register register;
      if ($cast(register, registers[i]) && register.is_harmless &&
          !register.is_read_only()) choices.push_back(register);
    end
  endfunction

  local task write_choice(link_register register);
    word_t data = $urandom();
    access(1, register.get_address(), data);
  endtask

  local task fill_logs();
    word_t data = 1 << LINK_TEST_START | $urandom() & LINK_TEST_FIELDS;
    report(LayerReportedErrorCorrectable);
    report(LayerReportedErrorNonfatal);
    access(1, model.link_test_control.get_address(), data);
    wait_clocks(SETTLED_CLOCKS);
  endtask

  local task report(layer_reported_error_e error);
    layer_report_sequence item = layer_report_sequence::type_id::create("item");
    item.reported_error = error;
    item.start(p_sequencer.rdi_sequencer, this);
  endtask

  local task note_logs();
    word_t data;
    access(0, model.link_status.get_address(), data);
    if (data[LINK_STATUS_CHANGED])
      situation_log::note("link_reset_with_change_logged");
    if (data[NONFATAL_ERROR_SEEN] || data[FATAL_ERROR_SEEN])
      situation_log::note("link_reset_with_error_logged");
    access(0, model.link_test_status.get_address(), data);
    if (data[LINK_TEST_BUSY])
      situation_log::note("link_reset_with_repair_waiting");
  endtask

  local task hold_reset();
    adapter_register_item item = adapter_register_item::type_id::create("item");
    start_item(item, -1, p_sequencer.register_sequencer);
    item.operation = AdapterRegisterOperationLinkReset;
    item.clocks = $urandom_range(HELD_MOST, HELD_LEAST);
    is_held = 1;
    finish_item(item);
    is_held = 0;
  endtask

  local task write_in_reset();
    word_t data = 1 << LINK_TEST_START;
    situation_log::note("VendorEventWrittenInLinkReset");
    if ($urandom_range(1))
      access(1, model.link_test_control.get_address(), data);
    else write_choice(choices[$urandom_range(choices.size() - 1)]);
  endtask

  // Checkers compare each read
  local task look();
    link_register registers[$] = choices;
    registers.push_back(model.link_capability);
    registers.push_back(model.link_control);
    registers.push_back(model.link_status);
    registers.push_back(model.uncorrectable_status);
    registers.push_back(model.correctable_status);
    registers.push_back(model.header_log_2);
    registers.push_back(model.testing_control);
    registers.push_back(model.advertised_adapter_low);
    registers.push_back(model.advertised_adapter_high);
    registers.push_back(model.link_test_control);
    registers.push_back(model.link_test_status);
    registers.push_back(model.find(LANE_MAP));
    registers.shuffle();
    foreach (registers[i]) begin
      word_t data;
      access(0, registers[i].get_address(), data);
    end
  endtask
endclass
