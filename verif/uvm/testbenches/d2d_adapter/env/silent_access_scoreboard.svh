// Scoreboard of the register accesses with a planted fault. It ignores the
// answers to the remote while software holds the registers in reset, as if none
// were sent
class silent_access_scoreboard extends register_access_scoreboard;
  local register_fault fault;
  local bit is_silent;

  `uvm_component_utils(silent_access_scoreboard)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(register_fault)::get(this, "", "fault", fault))
      `uvm_fatal("no_fault", "no register_fault named fault")
  endfunction

  virtual function void note_register_event(adapter_register_event item);
    is_silent = item.settings.link_reset;
    super.note_register_event(item);
  endfunction

  virtual function void note_message(sideband_packet packet);
    if (is_silent && is_completion(packet.opcode) &&
        packet.direction == SidebandDirectionToRemote) begin
      fault.moments++;
      return;
    end
    super.note_message(packet);
  endfunction
endclass
