// Software holds the registers of the link in reset for longer than a register
// access may wait, with the link up. The remote continues to write and read
// them, and so does software in some rounds. In every other round the PHY
// withholds the credits of the Adapter, which an answer doesn't need
class register_held_reset_sequence extends register_base_sequence;
  localparam int unsigned ROUNDS = 3;
  localparam int unsigned SOFTWARE_PERCENT = 25;
  localparam int unsigned TIMEOUTS_LEAST = 2;
  localparam int unsigned TIMEOUTS_MOST = 4;

  // Settings have been restored this long after the reset
  localparam int unsigned CLOCKS_AFTER = 100;
  localparam int unsigned SHOW_CLOCKS = 10;

  local virtual phy_report_if phy_report_vif;
  local bit is_held;
  local bit [ADDRESS_BITS-1:0] found[$];

  `uvm_object_utils(register_held_reset_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    vendor_register words[bit [ADDRESS_BITS-1:0]];
    if (!uvm_config_db #(virtual phy_report_if)::get(null, "", "phy_reports",
                                                    phy_report_vif))
      `uvm_fatal("no_interface", "no phy_report_if named phy_reports")
    vendor_register_map::fill(words);
    foreach (words[address])

      // Testbench writes its settings to that address, right after the
      // reset
      if (words[address].held() != 0 && address != ADAPTER_TIMING)
        found.push_back(address);
    situation_log::expect_one("reset_held_without_credit");
    for (int unsigned i = 0; i < ROUNDS; i++) begin
      settle();
      if (i % 2 == 1) spend_credits();

      // Access that is still open as the reset begins has to be answered too
      fork
        hold_reset();
        while (!is_held) use_any(p_sequencer.remote_sequencer);
      join_any
      look_at_flags();
      while (is_held) use_any(happens(SOFTWARE_PERCENT) ? p_sequencer.software_sequencer
                                                        : p_sequencer.remote_sequencer);
      if (p_sequencer.rdi_sequencer.cfg.withholds_credits)
        situation_log::note("reset_held_without_credit");
      wait fork;
      let_go();
      wait_clocks(CLOCKS_AFTER);
      read_all();
    end
    settle();
  endtask

  local task hold_reset();
    adapter_register_item item = adapter_register_item::type_id::create("item");
    start_item(item, -1, p_sequencer.register_sequencer);
    item.operation = AdapterRegisterOperationLinkReset;
    item.clocks = timeout_cycles * $urandom_range(TIMEOUTS_MOST,
                                                  TIMEOUTS_LEAST);
    is_held = 1;
    finish_item(item);
    is_held = 0;
  endtask

  // Checker knows which fields keep the write
  local task use_any(sideband_sequencer side);
    bit [ADDRESS_BITS-1:0] address = found[
        $urandom_range(found.size() - 1)];
    if ($urandom_range(1)) begin
      word_t data = $urandom();
      access(1, address, data);
    end else write_address(side, address, '1);
    if ($urandom_range(1)) read_one(side, address);
    else begin
      word_t seen;
      access(0, address, seen);
    end
  endtask

  // Flags of the trainer don't depend on this reset
  local task look_at_flags();
    word_t data;
    phy_report_vif.report_flags($urandom(), $urandom());
    wait_clocks(SHOW_CLOCKS);
    access(0, SHOWN_WORDS[ShownWordTrainStatus], data);
  endtask

  local task read_one(sideband_sequencer side,
                      bit [ADDRESS_BITS-1:0] address);
    register_read_sequence read =
        register_read_sequence::type_id::create("read");
    read.model = model;
    read.addresses = '{address};
    read.start(side, this);
  endtask

  local task read_all();
    foreach (found[i]) begin
      word_t data;
      access(0, found[i], data);
    end
  endtask
endclass
