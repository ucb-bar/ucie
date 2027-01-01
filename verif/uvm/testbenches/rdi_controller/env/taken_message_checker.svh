// Response that the block drops has no effect on it, so it must not count for
// the next link either. `refused_packet_checker` checks whether the block may
// drop it
class taken_message_checker extends rdi_message_checker;
  `uvm_component_utils(taken_message_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void write_message(sideband_packet packet);
    if (packet.direction == SidebandDirectionFromRemote && packet.was_refused &&
        sideband_message_table::get().is_link_management_response(
            packet.message)) return;
    super.write_message(packet);
  endfunction
endclass
