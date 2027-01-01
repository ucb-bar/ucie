// Remote reads and writes with the opcodes of the management interface,
// which the Adapter has to refuse
class management_request_sequence extends sideband_register_sequence;
  `uvm_object_utils(management_request_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  // Only an access to memory has such an opcode
  protected virtual function sideband_packet make_request(bit [4:0] free_tag);
    sideband_packet packet;
    do packet = super.make_request(free_tag);
    while (is_configuration_access(packet.opcode));
    packet.set_dms_opcode();
    return packet;
  endfunction
endclass
