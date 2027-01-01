// Remote reads Link Capability and Link Control, in either order
class link_default_sequence extends sideband_register_sequence;
  link_register_model model;

  local link_register targets[$];

  `uvm_object_utils(link_default_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task pre_start();
    super.pre_start();
    targets = '{model.link_capability, model.link_control};
    targets.shuffle();
    accesses = targets.size();
  endtask

  protected virtual function sideband_packet make_request(bit [4:0] free_tag);
    sideband_packet packet = sideband_packet::type_id::create("packet");
    link_register register = targets.pop_front();
    bit is_configuration;
    bit [23:0] target = model.sideband_address(register.get_address(),
                                               is_configuration);
    sideband_opcode_e wanted = is_configuration ? SidebandOpcodeConfigurationRead32
                                                : SidebandOpcodeMemoryRead32;
    if (!packet.randomize() with {
          opcode == wanted;
          address == target;
          byte_enable == 'hF;
          poison == 0;
          tag == free_tag;})
      `uvm_fatal("randomize", "read of a link register")
    return packet;
  endfunction
endclass
