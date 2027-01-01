// Requests with random data over every opcode, tag and address of the first
// block and of the configuration space. Words with side effects are only read
class register_random_packet_sequence extends sideband_register_sequence;
  link_register_model model;

  localparam int unsigned BLOCK_WORDS = 2048;
  localparam int unsigned CONFIGURATION_PERCENT = 10;
  localparam int unsigned CONFIGURATION_WORDS = 64;
  localparam int unsigned WRITE_PERCENT = 70;
  localparam int unsigned WORD_BYTES = register_bus_types_pkg::DATA_BITS / 8;

  `uvm_object_utils(register_random_packet_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  protected virtual function sideband_packet make_request(bit [4:0] free_tag);
    sideband_packet packet = sideband_packet::type_id::create("packet");
    bit is_long = $urandom_range(1);
    bit is_write = happens(WRITE_PERCENT);
    bit is_configuration;
    bit [register_bus_types_pkg::ADDRESS_BITS-1:0] address = pick_address();
    bit [23:0] target;
    sideband_opcode_e wanted;
    if (is_long) address[2] = 0;
    is_write &= may_be_written(address) &&
                (!is_long || may_be_written(address + WORD_BYTES));
    target = model.sideband_address(address, is_configuration);
    wanted = request_opcode(is_write, is_long, is_configuration);
    if (!packet.randomize() with {
          opcode == wanted;
          address == target;
          !is_write -> poison == 0;
          tag == free_tag;
        }) `uvm_fatal("randomize", "request with random data")
    return packet;
  endfunction

  local function bit [register_bus_types_pkg::ADDRESS_BITS-1:0] pick_address();
    if (happens(CONFIGURATION_PERCENT))
      return $urandom_range(CONFIGURATION_WORDS - 1) * WORD_BYTES;
    return model.block_base[0] + $urandom_range(BLOCK_WORDS - 1) * WORD_BYTES;
  endfunction

  local function bit may_be_written(
      bit [register_bus_types_pkg::ADDRESS_BITS-1:0] address);
    link_register register = model.find(address);
    return register == null || register.is_harmless;
  endfunction
endclass
