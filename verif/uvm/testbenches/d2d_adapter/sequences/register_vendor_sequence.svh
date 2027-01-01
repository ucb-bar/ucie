// Writes every word of the vendor blocks, and then uses those that hold their
// written value. Each side writes, and a nearby word has to stay unchanged. In
// between the PHY changes its reports, and gets commands
class register_vendor_sequence extends register_base_sequence;
  localparam int unsigned BLOCK_WORDS = 1024;
  localparam int unsigned ROUNDS = 2;
  localparam int unsigned SHOW_CLOCKS = 10;
  localparam int unsigned CONTROLLER_RESET_CLOCKS = 20;
  localparam int unsigned REPORTS = 4;
  localparam int unsigned COMMANDS = 12;
  localparam int unsigned ERRORS = 3;
  localparam int unsigned FLAG_ROUNDS = 6;
  localparam int unsigned CLEAR_FLAGS = 3;
  localparam int unsigned TRAINS_PERCENT = 70;
  localparam int unsigned POPS = 3;

  local virtual phy_report_if phy_report_vif;
  local vendor_register words[bit [ADDRESS_BITS-1:0]];

  local bit [ADDRESS_BITS-1:0] found[$];

  `uvm_object_utils(register_vendor_sequence)

  localparam int unsigned JOB_BIT = 31;

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    if (!uvm_config_db #(virtual phy_report_if)::get(null, "", "phy_reports",
                                                    phy_report_vif))
      `uvm_fatal("no_interface", "no phy_report_if named phy_reports")
    expect_reset_with("job_waiting");
    vendor_register_map::fill(words);
    foreach (words[address])
      if (words[address].held() != 0) found.push_back(address);
    settle();
    repeat (ERRORS) raise_error();
    write_all_words();
    reset_domain();
    repeat (REPORTS) show_reports();
    repeat (ROUNDS) begin
      found.shuffle();
      foreach (found[i]) use_register(i);
      repeat (COMMANDS) give_command();
      repeat (FLAG_ROUNDS) use_flags();
      repeat (POPS) take_two_results();
    end
    phy_report_vif.report_flags(1, 1);
    clock_reset_vif.apply_controller_reset(CONTROLLER_RESET_CLOCKS);

    // First read after the reset is the important one, and the others need
    // a link
    if ($urandom_range(1)) read_all();
    settle();
    foreach (found[i]) read_from_anywhere(found[i]);
    act_as_software(AdapterRegisterOperationLinkReset);
    read_all();
    settle();
    foreach (found[i]) if ($urandom_range(1)) write_whole(found[i]);
    reset_domain();
  endtask

  local task reset_domain();
    clock_reset_vif.apply_reset();
    p_sequencer.rdi_sequencer.link.wait_for_reset_exit();
    read_all();
    settle();
  endtask

  local task write_all_words();
    for (int unsigned i = 0; i < 2 * BLOCK_WORDS; i++) begin
      bit [ADDRESS_BITS-1:0] address = PHY_VENDOR_BASE + i * BYTES;
      word_t start;
      word_t ones = '1;
      word_t zeros = '0;
      if (model.find(address) != null) continue;
      access(0, address, start);
      access(1, address, ones);
      access(0, address, ones);
      access(1, address, zeros);
      access(0, address, zeros);
      access(1, address, start);
    end
  endtask

  local task raise_error();
    layer_spoiled_burst_sequence burst =
        layer_spoiled_burst_sequence::type_id::create("burst");
    word_t cleared = 1;
    word_t data;
    if (!burst.randomize()) `uvm_fatal("randomize", "words with an error")
    burst.start(p_sequencer.rdi_sequencer, this);
    settle();
    read_from_anywhere(ERROR_LOG);
    if ($urandom_range(1)) access(1, ERROR_LOG, cleared);
    read_from_anywhere(ERROR_LOG);
  endtask

  local task show_reports();
    shown_words_t shown;
    foreach (shown[i]) shown[i] = $urandom() & SHOWN_BITS[i];
    shown[ShownWordTrainStatus][SOFTWARE_TRAINS] = happens(TRAINS_PERCENT);
    phy_report_vif.shown = shown;
    wait_clocks(SHOW_CLOCKS);
    foreach (SHOWN_WORDS[i]) read_from_anywhere(SHOWN_WORDS[i]);
  endtask

  local task give_command();
    bit [ADDRESS_BITS-1:0] address = COMMAND_WORDS[
        $urandom_range(PHY_COMMANDS - 1)];
    if ($urandom_range(1)) show_reports();
    if ($urandom_range(1)) write_whole(address);
    else
      write_address($urandom_range(1) ? p_sequencer.remote_sequencer
                                      : p_sequencer.software_sequencer, address, '1);
    wait_clocks(SHOW_CLOCKS);
    read_from_anywhere(address);
  endtask

  // Second write arrives before the first one is answered. If there is one
  // result more than that, the last one has to stay available
  local task take_two_results();
    register_access_sequence item =
        register_access_sequence::type_id::create("item");
    phy_report_vif.offer_results($urandom_range(3, 2));
    wait_clocks(SHOW_CLOCKS);
    read_results();
    item.is_write = 1;
    item.address = TRAIN_CONTROL;
    item.data = 1 << COMMAND_BITS[PhyCommandTrainPop];
    item.is_doubled = 1;
    item.start(bus, this);
    wait_clocks(SHOW_CLOCKS);
    read_results();
    phy_report_vif.plays_results = 0;
  endtask

  local task read_results();
    word_t data;
    access(0, SHOWN_WORDS[ShownWordResultLow], data);
    access(0, SHOWN_WORDS[ShownWordResultHigh], data);
    access(0, SHOWN_WORDS[ShownWordTrainStatus], data);
  endtask

  local task use_flags();
    word_t clear = 1 << CLEAR_FLAGS;
    word_t data;
    if ($urandom_range(1)) phy_report_vif.report_flags($urandom(), $urandom());
    wait_clocks(SHOW_CLOCKS);
    access(0, SHOWN_WORDS[ShownWordTrainStatus], data);
    if ($urandom_range(1)) return;
    access(1, TRAIN_CONTROL, clear);
    wait_clocks(SHOW_CLOCKS);
    access(0, SHOWN_WORDS[ShownWordTrainStatus], data);
  endtask

  local task use_register(int unsigned index);
    bit [ADDRESS_BITS-1:0] address = found[index];
    word_t data;
    write_whole(address);
    look_at(index);

    // The other value in each bit shows which of them were written
    access(0, address, data);
    data = ~data;
    access(1, address, data, $urandom_range((1 << BYTES) - 2, 1));
    look_at(index);
    write_address(p_sequencer.remote_sequencer, address,
                  $urandom_range((1 << BYTES) - 1, 1));
    look_at(index);
    write_address(p_sequencer.software_sequencer, address,
                  $urandom_range((1 << BYTES) - 1, 1));
    look_at(index);
    if (address != TRAIN_JOB) return;
    if ($urandom_range(1)) begin
      data = $urandom() | 1 << JOB_BIT;
      access(1, address, data);
      wait_clocks(SHOW_CLOCKS);
      reset_controller("job_waiting");
      settle();
      look_at(index);
    end
    phy_report_vif.take_job();
    wait_clocks(SHOW_CLOCKS);
    look_at(index);
  endtask

  local task write_whole(bit [ADDRESS_BITS-1:0] address);
    word_t data = $urandom();
    access(1, address, data);
  endtask

  // Checker compares each read
  local task look_at(int unsigned index);
    read_from_anywhere(found[index]);
    if (found[index] == VENDOR_ID) begin
      read_from_anywhere(PHY_VENDOR_BASE);
      read_from_anywhere(ADAPTER_VENDOR_BASE);
    end
    read_from_anywhere(found[(index + 1) % found.size()]);
  endtask

  local task read_from_anywhere(bit [ADDRESS_BITS-1:0] address);
    word_t data;
    randcase
      2: access(0, address, data);
      1: read_address(p_sequencer.remote_sequencer, address);
      1: read_address(p_sequencer.software_sequencer, address);
    endcase
  endtask

  local task read_address(sideband_sequencer side,
                          bit [ADDRESS_BITS-1:0] address);
    register_read_sequence reads =
        register_read_sequence::type_id::create("reads");
    reads.model = model;
    reads.addresses = '{address};
    reads.start(side, this);
  endtask

  local task read_all();
    word_t data;
    foreach (found[i]) access(0, found[i], data);
    access(0, PHY_VENDOR_BASE, data);
    access(0, ADAPTER_VENDOR_BASE, data);
    access(0, SHOWN_WORDS[ShownWordTrainStatus], data);
  endtask
endclass
