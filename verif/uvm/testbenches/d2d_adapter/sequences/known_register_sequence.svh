// Remote or the Protocol Layer reads and writes registers that the model
// knows. It only writes where that does no harm
class known_register_sequence extends sideband_register_sequence;
  link_register_model model;

  localparam int unsigned WRITE_PERCENT = 50;

  `uvm_object_utils(known_register_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  protected virtual function sideband_packet make_request(bit [4:0] free_tag);
    sideband_packet packet = sideband_packet::type_id::create("packet");
    bit is_write = !only_reads && happens(WRITE_PERCENT);
    bit is_configuration;
    bit is_long;
    sideband_opcode_e wanted;
    bit [23:0] target;
    link_register register = model.pick_register(is_write);
    target = model.sideband_address(register.get_address(), is_configuration);

    // The other half of a long access is another register, whose write may do
    // harm
    is_long = !is_write && $urandom_range(1);
    if (is_long) target[2] = 0;
    wanted = request_opcode(is_write, is_long, is_configuration);
    if (!packet.randomize() with {
          opcode == wanted;
          address == target;
          !is_write -> poison == 0;
          tag == free_tag;})
      `uvm_fatal("randomize", "request for a known register")
    return packet;
  endfunction
endclass
