typedef enum int {
  RegisterAnswerAnswersRemote,
  RegisterAnswerAnswersProtocol
} register_answer_rule_e;

// Checks that no register of this design refuses a legal access, from any of
// its access paths. The checkers of the values don't detect a vendor register
// that refuses. This class also counts which registers were reached on which
// path
class register_answer_checker extends adapter_checker #(register_answer_rule_e);
  uvm_analysis_imp_protocol #(sideband_packet, register_answer_checker)
      protocol_imp;
  link_register_model model;

  // Set by a test that has to reach every register
  bit wants_all;

  local vendor_register vendor_words[bit [ADDRESS_BITS-1:0]];
  local sideband_packet requests[register_answer_rule_e][bit [4:0]];

  // Indexed by the access path and by read or write
  local bit is_reached[register_answer_rule_e][bit][bit [ADDRESS_BITS-1:0]];

  `uvm_component_utils(register_answer_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    protocol_imp = new("protocol_imp", this);
    vendor_register_map::fill(vendor_words);
  endfunction

  virtual function string rule_name(register_answer_rule_e rule);
    return rule.name();
  endfunction

  protected function bit is_built(bit [ADDRESS_BITS-1:0] address);
    return model.find(address) != null || vendor_words.exists(address);
  endfunction

  virtual function void restart();
    requests.delete();
  endfunction

  virtual function void note_message(sideband_packet packet);
    if (is_register_request(packet.opcode) && packet.direction == SidebandDirectionFromRemote)
      requests[RegisterAnswerAnswersRemote][packet.tag] = packet;
    if (is_completion(packet.opcode) && packet.direction == SidebandDirectionToRemote)
      note_completion(packet, RegisterAnswerAnswersRemote);
  endfunction

  virtual function void write_protocol(sideband_packet packet);
    if (is_register_request(packet.opcode))
      requests[RegisterAnswerAnswersProtocol][packet.tag] = packet;
    if (is_completion(packet.opcode))
      note_completion(packet, RegisterAnswerAnswersProtocol);
  endfunction

  local function void note_completion(sideband_packet packet,
                                      register_answer_rule_e way);
    sideband_packet request;
    if (packet.is_stall() || !requests.exists(way) ||
        !requests[way].exists(packet.tag)) return;
    request = requests[way][packet.tag];
    requests[way].delete(packet.tag);
    if (request.poison || request.is_broken_request()) return;
    judge_answer(request, packet.status == SidebandStatusSuccessfulCompletion, way);
  endfunction

  protected virtual function void judge_answer(sideband_packet request,
                                               bit is_accepted,
                                               register_answer_rule_e way);
    int unsigned words = is_64_bit_request(request.opcode) ? 2 : 1;
    for (int unsigned i = 0; i < words; i++)
      if (!is_built(bus_address_of(model, request, i))) return;
    `AGENT_CHECK_RULE(way, is_accepted, ("expected the answer SC to %s, actual UR",
                                   request.convert2string()))
    if (is_accepted)
      for (int unsigned i = 0; i < words; i++)
        is_reached[way][is_register_read(request.opcode)][
            bus_address_of(model, request, i)] = 1;
  endfunction

  virtual function void check_phase(uvm_phase phase);
    bit [ADDRESS_BITS-1:0] addresses[$];
    register_answer_rule_e way = way.first();
    super.check_phase(phase);
    if (!wants_all) return;
    vendor_register_map::find_built(model, addresses);
    do begin
      foreach (addresses[i]) begin
        want_reached(way, 1, addresses[i]);
        want_reached(way, 0, addresses[i]);
      end
      `uvm_info("registers_reached", $sformatf(
          "%s, %0d of %0d read, %0d written", way.name(),
          is_reached[way][1].size(), addresses.size(),
          is_reached[way][0].size()), UVM_LOW)
      way = way.next();
    end while (way != way.first());
  endfunction

  local function void want_reached(register_answer_rule_e way, bit is_read,
                                   bit [ADDRESS_BITS-1:0] address);
    if (is_reached[way][is_read].exists(address)) return;
    `uvm_error("register_not_reached", $sformatf(
        "expected a %s of 0x%0h for %s, actual none",
        is_read ? "read" : "write", address, way.name()))
  endfunction
endclass
