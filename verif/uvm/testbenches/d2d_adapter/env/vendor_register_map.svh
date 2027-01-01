// All words of the two vendor blocks that have a field. The other words read 0.
// The two words with the capabilities of this die and the faults of the
// sideband belong to the link register model
class vendor_register_map;
  localparam int unsigned FLAGS_OF_TRAIN_MODE = 5;
  localparam int unsigned COMMANDS_OF_TRAINING = 7;
  localparam int unsigned STATE_REQUESTS = 3;

  static function void fill(ref vendor_register words[bit [ADDRESS_BITS-1:0]]);
    vendor_register word;
    void'(describe(words, PHY_VENDOR_BASE, PHY_BLOCK_HEADER));
    void'(describe(words, PHY_VENDOR_BASE + BLOCK_LENGTH, BLOCK_BYTES));
    void'(describe(words, ADAPTER_VENDOR_BASE, ADAPTER_BLOCK_HEADER));
    void'(describe(words, ADAPTER_VENDOR_BASE + BLOCK_LENGTH, BLOCK_BYTES));
    word = describe(words, LINK_INTEGRATION, 1);
    word.add(0, 1, VendorFieldKindHeldSticky);
    word.add(1, 5, VendorFieldKindHeldSticky);
    word.add(6, 1, VendorFieldKindHeldSticky);
    word = describe(words, TERMINATION_BY_RATE, RATES_TERMINATED);
    word.add(0, 8, VendorFieldKindHeldSticky);
    word.add(8, 8, VendorFieldKindHeldSticky);
    word = describe(words, TRAIN_MODE);
    for (int unsigned i = 0; i < FLAGS_OF_TRAIN_MODE; i++)
      word.add(i, 1, VendorFieldKindHeldSticky);
    word.add(8, 24, VendorFieldKindHeldSticky);
    word = describe(words, RECALIBRATION_CONTROL);
    word.add(0, 1, VendorFieldKindHeld);
    for (int unsigned i = 1; i <= 3; i++) word.add(i, 1, VendorFieldKindCommand);
    word.add(16, 9, VendorFieldKindHeld);
    word = describe(words, TRAIN_JOB);
    word.add(0, 1, VendorFieldKindHeld);
    word.add(1, 2, VendorFieldKindHeld);
    word.add(3, 5, VendorFieldKindHeld);
    word.add(31, 1, VendorFieldKindJob);
    word = describe(words, TRAIN_CONTROL);
    for (int unsigned i = 0; i < COMMANDS_OF_TRAINING; i++)
      word.add(i, 1, VendorFieldKindCommand);
    word = describe(words, TRAIN_EDGES);
    word.add(0, 8, VendorFieldKindHeldSticky);
    word.add(8, 8, VendorFieldKindHeldSticky);
    word = describe(words, TRAIN_TIMING, TRAIN_CLOCKS << 8);
    word.add(8, 24, VendorFieldKindHeldSticky);
    word = describe(words, CALIBRATION_CONTROL);
    word.add(0, 1, VendorFieldKindCommand);
    describe_timers(words);
    describe_status(words);
    word = describe(words, PHY_WORDS, WORDS_IN_PHY);
    word.add(TX_WORDS_LSB, WORDS_IN_PHY_BITS, VendorFieldKindHeldForThisDie);
    word.add(RX_WORDS_LSB, WORDS_IN_PHY_BITS, VendorFieldKindHeldForThisDie);
    word = describe(words, VENDOR_ID, CONSORTIUM_ID);
    word.add(0, VENDOR_ID_BITS, VendorFieldKindHeldForThisDie);
    word = describe(words, PROTOCOL_CONTROL);
    for (int unsigned i = 0; i < STATE_REQUESTS; i++) word.add(i, 1, VendorFieldKindHeld);
    word = describe(words, ERROR_LOG);
    word.add(0, 1, VendorFieldKindLogged);
    word = describe(words, ERROR_MASK, 1);
    word.add(0, 1, VendorFieldKindHeldSticky);
  endfunction

  // All register addresses of this design, including those of the vendor
  static function void find_built(link_register_model model,
                                  ref bit [ADDRESS_BITS-1:0] addresses[$]);
    vendor_register words[bit [ADDRESS_BITS-1:0]];
    uvm_reg registers[$];
    model.get_registers(registers);
    foreach (registers[i]) addresses.push_back(registers[i].get_address());
    fill(words);
    foreach (words[address])
      if (model.find(address) == null) addresses.push_back(address);
  endfunction

  local static function void describe_timers(
      ref vendor_register words[bit [ADDRESS_BITS-1:0]]);
    vendor_register word;
    word = describe(words, HANDSHAKE_TIMER, HANDSHAKE_CLOCKS);
    word.add(0, 24, VendorFieldKindHeldSticky);
    word = describe(words, RESET_TIMER, RESET_CLOCKS);
    word.add(0, 24, VendorFieldKindHeldSticky);
    word = describe(words, LINKERROR_TIMER, LINKERROR_CLOCKS);
    word.add(0, 24, VendorFieldKindHeldSticky);
  endfunction

  local static function void describe_status(
      ref vendor_register words[bit [ADDRESS_BITS-1:0]]);
    foreach (SHOWN_WORDS[i]) begin
      vendor_register word = describe(words, SHOWN_WORDS[i]);
      word.add(0, vendor_register::WORD_BITS, VendorFieldKindShown);
    end
  endfunction

  local static function vendor_register describe(
      ref vendor_register words[bit [ADDRESS_BITS-1:0]],
      input bit [ADDRESS_BITS-1:0] address, bit [31:0] start = 0);
    describe = new(address, start);
    words[address] = describe;
  endfunction
endclass
