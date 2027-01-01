// Checker of FDI's configuration bus with a planted fault. It receives packets
// with one error, as if the design had made it
class faulty_software_checker extends sideband_link_checker;
  access_fault_e fault;

  // Number of times that the fault could be detected
  int unsigned moments;

  `uvm_component_utils(faulty_software_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(access_fault_e)::get(this, "", "fault", fault))
      `uvm_fatal("no_fault", "no fault set for this checker")
  endfunction

  virtual function void write(sideband_packet packet);
    super.write(spoil(packet));
    if (fault == AccessFaultReusesTagOnFdi && is_register_request(packet.opcode)) begin
      moments++;
      super.write(packet);
    end
  endfunction

  local function sideband_packet spoil(sideband_packet packet);
    sideband_packet spoiled;
    if (!is_completion(packet.opcode) || packet.is_stall() ||
        !(fault inside {
            [AccessFaultCompletesNothingOnFdi:AccessFaultCompletesOtherLengthOnFdi]}))
      return packet;
    if (!$cast(spoiled, packet.clone())) `uvm_fatal("clone", "not a packet")
    spoiled.start_time = packet.start_time;
    spoiled.direction = packet.direction;
    moments++;
    case (fault)
      AccessFaultCompletesNothingOnFdi:    spoiled.tag ^= 1 << $urandom_range(4);
      AccessFaultCompletesOtherBytesOnFdi: spoiled.byte_enable ^= 1;
      AccessFaultCompletesOtherLengthOnFdi:
        spoiled.opcode = packet.opcode == SidebandOpcodeCompletionWith64Data
            ? SidebandOpcodeCompletionWith32Data : SidebandOpcodeCompletionWith64Data;
      default: ;
    endcase
    return spoiled;
  endfunction
endclass
