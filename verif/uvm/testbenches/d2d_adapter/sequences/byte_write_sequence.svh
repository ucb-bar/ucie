// Remote or the Protocol Layer writes some bytes of one register
class byte_write_sequence extends sideband_register_sequence;
  link_register_model model;
  bit [ADDRESS_BITS-1:0] address;
  bit [BYTES-1:0] enables;

  // For a long write, the data of the adjacent word is random or not written
  bit is_long;

  // For a short write, to a register for which not every value is harmless
  bit has_data;
  bit [link_register::WORD_BITS-1:0] data;

  constraint only_one_c { accesses == 1; }

  `uvm_object_utils(byte_write_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  protected virtual function sideband_packet make_request(bit [4:0] free_tag);
    sideband_packet packet = sideband_packet::type_id::create("packet");
    bit is_configuration;
    bit [23:0] target = model.sideband_address(this.address,
                                               is_configuration);
    sideband_opcode_e wanted = request_opcode(1, is_long, is_configuration);
    bit [2*BYTES-1:0] all_enables = enables;
    if (is_long) begin
      bit [BYTES-1:0] others = $urandom_range(1) ? $urandom() : '0;
      all_enables = target[2] ? {enables, others} : {others, enables};
      target[2] = 0;
    end
    if (!packet.randomize() with {
          opcode == wanted;
          address == target;
          byte_enable == all_enables;
          has_data -> data[link_register::WORD_BITS-1:0] == local::data;
          poison == 0;
          tag == free_tag;})
      `uvm_fatal("randomize", "write of some bytes")
    return packet;
  endfunction
endclass
