// Random accesses to the registers that never set the trigger of the mailbox.
// Whichever side sets it starts an access, and the testbench only follows the
// accesses of software on the bus
class random_register_sequence extends sideband_register_sequence;
  local static design_register_model model;

  `uvm_object_utils(random_register_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  protected virtual function sideband_packet make_request(bit [4:0] free_tag);
    do make_request = super.make_request(free_tag);
    while (sets_trigger(make_request));
  endfunction

  local function bit sets_trigger(sideband_packet packet);
    bit is_configuration;
    if (model == null) model = create_link_registers("traffic_model");
    return !is_register_read(packet.opcode) &&
           packet.byte_enable[0] && packet.data[0] &&
           packet.address == model.sideband_address(
               model.mailbox_control.get_address(), is_configuration) &&
           is_configuration_access(packet.opcode) == is_configuration;
  endfunction
endclass
