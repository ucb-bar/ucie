// Remote or the Protocol Layer reads some registers one after the other
class register_read_sequence extends sideband_register_sequence;
  link_register_model model;

  // Set before the start
  link_register targets[$];
  bit [ADDRESS_BITS-1:0] addresses[$];

  `uvm_object_utils(register_read_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task pre_start();
    super.pre_start();
    foreach (targets[i]) addresses.push_back(targets[i].get_address());
    addresses.shuffle();
    accesses = addresses.size();
  endtask

  protected virtual function sideband_packet make_request(bit [4:0] free_tag);
    sideband_packet packet = sideband_packet::type_id::create("packet");
    bit is_configuration;
    bit [23:0] target = model.sideband_address(addresses.pop_front(),
                                               is_configuration);
    sideband_opcode_e wanted = request_opcode(0, 0, is_configuration);
    if (!packet.randomize() with {
          opcode == wanted;
          address == target;
          byte_enable == 'hF;
          poison == 0;
          tag == free_tag;})
      `uvm_fatal("randomize", "read of a register")
    return packet;
  endfunction
endclass
