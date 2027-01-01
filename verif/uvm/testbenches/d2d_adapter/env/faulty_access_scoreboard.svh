// Scoreboard of the register accesses with a planted fault. It receives them
// with one error, as if the design had made it
class faulty_access_scoreboard extends register_access_scoreboard;
  access_fault_e fault;

  // Number of times that the fault could be detected
  int unsigned moments;

  local bit lost_tags[bit [4:0]];

  // Open requests to a layer that doesn't exist, and all others, by the
  // requesting side and the tag. Those with a twin open at the same time are
  // marked
  local sideband_packet open_requests[bit [5:0]];
  local bit has_twin[bit [5:0]];

  // Time of the last RDI entry into Active
  local realtime training_ended;

  // Requests that arrived before the link was up
  local bit training_tags[bit [4:0]];

  // Request that arrived without a link and has no answer yet
  local sideband_packet old_request;

  `uvm_component_utils(faulty_access_scoreboard)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(access_fault_e)::get(this, "", "fault", fault))
      `uvm_fatal("no_fault", "no fault set for this checker")
  endfunction

  virtual function void note_message(sideband_packet packet);
    if (fault == AccessFaultAnswersOldRequest) follow_old_request(packet);
    if (fault == AccessFaultDropsTrainingAccess && is_dropped(packet)) return;
    if (is_spoiled_beside_twin(packet, 1)) begin
      if (fault == AccessFaultLosesAnswerBesideTwin) return;
      super.note_message(packet);
    end
    super.note_message(spoil(packet));
    if (fault == AccessFaultAnswersRemoteTwice && is_completion(packet.opcode) &&
        packet.direction == SidebandDirectionToRemote && !packet.is_stall()) begin
      moments++;
      super.note_message(packet);
    end
  endfunction

  virtual function void note_rdi_change(logic [3:0] from, layer_event item);
    super.note_rdi_change(from, item);
    if (is_active(link.rdi) && !is_active(from)) training_ended = $realtime;
    if (is_link_down(link.rdi) && old_request != null &&
        old_request.start_time < link.link_since) old_request = null;
  endfunction

  local function bit is_dropped(sideband_packet packet);
    if (is_register_request(packet.opcode) && packet.direction == SidebandDirectionFromRemote)
      if (link.has_new_link() && !link.was_lost(packet))
        training_tags[packet.tag] = 1;
      else training_tags.delete(packet.tag);
    if (!is_completion(packet.opcode) || packet.direction == SidebandDirectionFromRemote ||
        packet.is_stall() || !training_tags.exists(packet.tag)) return 0;
    training_tags.delete(packet.tag);
    moments++;
    return 1;
  endfunction

  local function void follow_old_request(sideband_packet packet);
    if (is_register_request(packet.opcode) && packet.direction == SidebandDirectionFromRemote &&
        link.was_lost(packet)) old_request = packet;
    else if (old_request != null) begin
      if ((is_register_request(packet.opcode) || is_completion(packet.opcode))
          && packet.tag == old_request.tag) old_request = null;
      else if (packet.direction == SidebandDirectionToRemote && link.has_link &&
               packet.start_time > link.link_since) answer_old_request();
    end
  endfunction

  local function void answer_old_request();
    sideband_packet answer = sideband_packet::type_id::create("answer");
    answer.opcode = SidebandOpcodeCompletionWithoutData;
    answer.direction = SidebandDirectionToRemote;
    answer.tag = old_request.tag;
    answer.start_time = $realtime;
    old_request = null;
    moments++;
    super.note_message(answer);
  endfunction

  // Follows the requests. Returns 1 for an answer to a request for a layer that
  // doesn't exist, if the same request to another layer was open at the same
  // time
  local function bit is_spoiled_beside_twin(sideband_packet packet,
                                            bit is_remote);
    bit [5:0] key = {is_remote, packet.tag};
    bit is_marked;
    bit was_training;
    if (!(fault inside {AccessFaultLosesAnswerBesideTwin, AccessFaultAnswersTwiceBesideTwin}))
      return 0;
    if (is_register_request(packet.opcode) &&
        (packet.direction == SidebandDirectionFromRemote) == is_remote) begin
      has_twin.delete(key);
      foreach (open_requests[other])
        if (are_twins(open_requests[other], packet)) begin
          has_twin[other] = 1;
          has_twin[key] = 1;
        end
      open_requests[key] = packet;
      return 0;
    end
    if (!is_completion(packet.opcode) || packet.is_stall() ||
        (packet.direction == SidebandDirectionToRemote) != is_remote ||
        !open_requests.exists(key)) return 0;
    was_training = open_requests[key].start_time < training_ended;
    is_marked = has_twin.exists(key) &&
                open_requests[key].has_undefined_destination();
    open_requests.delete(key);
    has_twin.delete(key);

    // One lost answer is enough. In a training it would also break a second
    // rule
    if (fault == AccessFaultLosesAnswerBesideTwin)
      is_marked &= moments == 0 && is_active(link.rdi) && !was_training;
    moments += 32'(is_marked);
    return is_marked;
  endfunction

  local function bit are_twins(sideband_packet one, sideband_packet other);
    return one.opcode == other.opcode && one.address == other.address &&
           one.byte_enable == other.byte_enable && one.data == other.data &&
           one.has_undefined_destination() != other.has_undefined_destination();
  endfunction

  virtual function void write_local(sideband_packet packet);
    if (is_spoiled_beside_twin(packet, 0)) begin
      if (fault == AccessFaultLosesAnswerBesideTwin) return;
      super.write_local(packet);
    end
    if (is_completion(packet.opcode) && !packet.is_stall()) begin
      if (fault == AccessFaultLosesCompletion) begin
        if (lost_tags.size() == 0) lost_tags[packet.tag] = 1;
        if (lost_tags.exists(packet.tag)) begin
          moments++;
          return;
        end
      end
      if (fault == AccessFaultCompletesTwice) begin
        moments++;
        super.write_local(packet);
      end
    end
    super.write_local(spoil(packet));
  endfunction

  // All subscribers share the packet, so a change needs a copy
  local function sideband_packet spoil(sideband_packet packet);
    sideband_packet changed;
    if (!$cast(changed, packet.clone())) `uvm_fatal("clone", "not a packet")
    if (fault == AccessFaultAnswersPoison && is_register_request(packet.opcode) &&
        !packet.poison) begin
      changed.poison = 1;
      moments++;
    end
    if (is_completion(packet.opcode) &&
        packet.status == SidebandStatusUnsupportedRequest && is_to_be_served(packet)) begin
      changed.status = SidebandStatusSuccessfulCompletion;
      moments++;
    end
    return changed;
  endfunction

  // Refusal has the header of its request
  local function bit is_to_be_served(sideband_packet refusal);
    sideband_packet request = sideband_packet::type_id::create("request");
    request.location = refusal.location;
    request.unpack_bits(refusal.data, 0);
    if (request.poison) return 0;
    if (request.has_undefined_destination())
      return fault == AccessFaultServesUndefinedDestination;
    if (request.is_broken_request()) return fault == AccessFaultServesBrokenRequest;
    return fault == AccessFaultServesReservedBlock && has_reserved_block(request);
  endfunction

  local function bit has_reserved_block(sideband_packet request);
    bit [3:0] first = is_configuration_access(request.opcode)
                          ? FIRST_BLOCK : LAST_MEMORY_BLOCK;
    return request.address[23:20] > first &&
           request.address[23:20] < SHADOWED_REGISTERS;
  endfunction

  virtual function void write_target(register_target_access access);
    register_target_access changed =
        register_target_access::type_id::create("changed");
    changed.request = access.request;
    changed.response = access.response;
    if (fault inside {AccessFaultAccessesTwice, AccessFaultHidesAccess, AccessFaultChangesAnswer})
      moments++;
    if (fault == AccessFaultHidesAccess) return;
    if (fault == AccessFaultNamesWrongSender) begin
      changed.request.is_remote = !access.request.is_remote;
      moments++;
    end
    if (fault == AccessFaultChangesAnswer)
      changed.response.is_unsupported = !access.response.is_unsupported;
    super.write_target(changed);
    if (fault == AccessFaultAccessesTwice) super.write_target(access);
  endfunction
endclass
