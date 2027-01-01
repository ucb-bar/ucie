// Writes each byte of every word in the blocks and reads the words back,
// including those of parts that this design doesn't have. Registers with side
// effects are left to their own tests
class register_every_word_sequence extends register_base_sequence;
  localparam int unsigned BLOCK_WORDS = 1024;

  // First of the blocks is twice as long as the others
  localparam int unsigned FIRST_WORDS = 2 * BLOCK_WORDS;
  localparam int unsigned OTHERS_PERCENT = 10;
  localparam word_t LEVELS[2] = '{'1, '0};

  `uvm_object_utils(register_every_word_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    settle();
    for (int unsigned i = 0; i < FIRST_WORDS; i++)
      use_word(model.block_base[0] + i * BYTES);
    settle();
  endtask

  local task use_word(bit [ADDRESS_BITS-1:0] address);
    link_register register = model.find(address);
    word_t data;
    access(0, address, data);
    if (register != null && !register.is_harmless) return;
    for (int unsigned i = 0; i < BYTES; i++) begin
      data = $urandom();
      access(1, address, data, 1 << i);
    end

    // Every bit rises and falls again
    foreach (LEVELS[i]) begin
      data = LEVELS[i];
      access(1, address, data);
      access(0, address, data);
    end
    if (happens(OTHERS_PERCENT)) use_from_the_side(address);
  endtask

  local task use_from_the_side(bit [ADDRESS_BITS-1:0] address);
    sideband_sequencer side = $urandom_range(1) ? p_sequencer.remote_sequencer
                                                : p_sequencer.software_sequencer;
    register_read_sequence reads =
        register_read_sequence::type_id::create("reads");
    write_address(side, address, $urandom_range((1 << BYTES) - 1, 1));
    reads.model = model;
    reads.addresses = '{address};
    reads.start(side, this);
  endtask
endclass
