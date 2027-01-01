// One layer's end of the configuration bus. It sends packets phase by phase,
// tracks the available credits and returns credits for received packets.
class layer_config_channel extends uvm_object;
  bit                          valid;
  bit [CONFIG_WIDTH_MAX-1:0]   phase;
  bit                          credit;

  int unsigned                 width;
  int unsigned                 partner_credits;
  random_delay                 gap_delay;
  bit                          withholds_credits;
  int unsigned                 credits_to_return;

  int unsigned                 messages_begun;
  int unsigned                 messages_dropped;

  // Informs the monitor of the length of packets with a corrupted header
  layer_link_status            link;

  local layer_seq_item         pending_packets[$];
  local layer_seq_item         current_packet;
  local bit                    has_begun;
  local bit [127:0]            bits_left;
  local int unsigned           phases_left;
  local int unsigned           credits;
  local int unsigned           gap;
  local bit                    is_leaving_for_reset;
  local layer_packet_assembler received;
  local int unsigned           credit_gap;

  `uvm_object_utils(layer_config_channel)

  function new(string name = "");
    super.new(name);
    received = layer_packet_assembler::type_id::create("received");
  endfunction

  function void add(layer_seq_item item);
    pending_packets.push_back(item);
  endfunction

  function bit is_idle();
    return current_packet == null && pending_packets.size() == 0;
  endfunction

  // Called in each clock in which the state could move to Reset. A packet that
  // has to be interrupted by the move starts now and delays the move.
  function bit holds_reset();
    is_leaving_for_reset = 1;
    if (current_packet != null && current_packet.phases_in_reset != 0)
      return phases_left > current_packet.phases_in_reset;
    foreach (pending_packets[i])
      if (pending_packets[i].phases_in_reset != 0 && credits != 0) return 1;
    return 0;
  endfunction

  // Called in each clock with a link that is up or in training, before step()
  function void drop_old_packets(logic [3:0] status, bit is_up);
    layer_seq_item kept[$];
    foreach (pending_packets[i])
      if (pending_packets[i].is_from_old_link &&
          (is_up || !pending_packets[i].outlasts_training_start))
        pending_packets[i].finish(status, 1);
      else kept.push_back(pending_packets[i]);
    pending_packets = kept;
  endfunction

  // Called in each clock without a link. A packet that has already started
  // still ends. The credit of a packet that has not started is available again.
  function void drop_messages(logic [3:0] status, bit drops_answers = 0,
                              bit drops_requests = 0);
    layer_seq_item kept[$];
    foreach (pending_packets[i])
      if (needs_link(pending_packets[i], drops_answers, drops_requests)) begin
        messages_dropped += is_message(pending_packets[i].packet.opcode);
        pending_packets[i].finish(status, 1);
      end else kept.push_back(pending_packets[i]);
    pending_packets = kept;
    if (current_packet == null || has_begun ||
        !needs_link(current_packet, drops_answers, drops_requests)) return;
    if (!is_completion(current_packet.packet.opcode)) credits++;
    messages_dropped += is_message(current_packet.packet.opcode);
    if (has_wrong_length(current_packet.packet))
      void'(link.spoiled_lengths.pop_back());
    current_packet.finish(status, 1);
    current_packet = null;
    phases_left = 0;
  endfunction

  // PHY's own register accesses don't need a link. In some tests a remote
  // completion has a destination that looks like such an access.
  local function bit needs_link(layer_seq_item item, bit drops_answers,
                                bit drops_requests);
    sideband_packet packet = item.packet;
    if (item.is_from_old_link) return 0;
    return is_message(packet.opcode) ||
           drops_requests && is_register_request(packet.opcode) ||
           drops_answers && is_completion(packet.opcode) &&
           (packet.destination[2] || packet.keeps_route);
  endfunction

  function void restart();
    valid = 0;
    phase = 0;
    credit = 0;
    is_leaving_for_reset = 0;
    credits = partner_credits;
    credits_to_return = 0;
    phases_left = 0;
    received.restart();
    received.width = width;
    link.spoiled_lengths.delete();

    // Last phase may already be on the bus, but the receiver hasn't
    // accepted it
    if (current_packet != null) current_packet.finish(StatusReset, 1);
    current_packet = null;
    foreach (pending_packets[i]) pending_packets[i].finish(StatusReset, 1);
    pending_packets.delete();
  endfunction

  function void step(layer_clock_request clock, logic partner_valid,
                     logic [CONFIG_WIDTH_MAX-1:0] partner_phase,
                     logic partner_credit, logic [3:0] status);
    if (partner_credit === 1 && credits < partner_credits) credits++;
    if (partner_valid === 1) take_phase(partner_phase);
    return_credits(clock);
    if (status == StatusReset) drop_late_starters();
    send_phases(clock, status);
    is_leaving_for_reset = 0;
  endfunction

  // State has changed without an interruption of these packets, so they are
  // dropped
  local function void drop_late_starters();
    layer_seq_item kept[$];
    foreach (pending_packets[i])
      if (pending_packets[i].phases_in_reset != 0)
        pending_packets[i].finish(StatusReset, 1);
      else kept.push_back(pending_packets[i]);
    pending_packets = kept;
  endfunction

  local function void take_phase(logic [CONFIG_WIDTH_MAX-1:0] partner_phase);
    bit [63:0] header, data;
    if (received.add_phase(partner_phase, header, data) &&
        !is_completion(header[4:0])) begin
      credits_to_return++;
      credit_gap = gap_delay.draw();
    end
  endfunction

  local function void return_credits(layer_clock_request clock);
    credit = 0;
    if (credits_to_return == 0 || withholds_credits) return;
    clock.need();
    if (credit_gap > 0) credit_gap--;
    else if (clock.is_granted()) begin
      credit = 1;
      credits_to_return--;
    end
  endfunction

  local function void send_phases(layer_clock_request clock,
                                  logic [3:0] status);
    valid = 0;
    if (phases_left == 0) begin
      current_packet = null;
      if (gap > 0) gap--;
      else choose_packet();
    end
    if (current_packet == null) return;
    clock.need();
    if (!clock.is_granted()) return;
    valid = 1;
    if (!has_begun) messages_begun += is_message(current_packet.packet.opcode);
    has_begun = 1;
    phase = bits_left & ((64'h1 << width) - 1);
    bits_left >>= width;
    phases_left--;
    if (phases_left != 0) return;
    gap = choose_gap();

    // Finishes with the last phase, so that the next packet can follow without
    // a gap
    current_packet.finish(status);
  endfunction

  // If the last opcode announced a wrong length, the receiver needs a gap to
  // find the next packet
  local function int unsigned choose_gap();
    bit [4:0] opcode = current_packet.packet.opcode_sent();
    choose_gap = gap_delay.draw();
    if (current_packet.packet.error == SidebandErrorReservedOpcode && choose_gap == 0) return 1;
    if (choose_gap == 0 && opcode != current_packet.packet.opcode)
      choose_gap = !is_defined_opcode(opcode) ||
                   carries_data(opcode) != carries_data(current_packet.packet.opcode);
  endfunction

  local function bit has_wrong_length(sideband_packet packet);
    return packet.error inside {SidebandErrorFlippedHeaderBit, SidebandErrorReservedOpcode};
  endfunction

  // Completions need no credit, so they may pass a request that waits for one.
  // The receiver decides by the opcode on the bus.
  local function void choose_packet();
    foreach (pending_packets[i]) begin
      sideband_packet packet = pending_packets[i].packet;
      bit needs_credit = !is_completion(packet.opcode_sent());
      if (needs_credit && credits == 0 &&
          pending_packets[i].error != LayerErrorConfigWithoutCredit ||
          pending_packets[i].phases_in_reset != 0 && !is_leaving_for_reset) continue;
      current_packet = pending_packets[i];
      has_begun = 0;
      pending_packets.delete(i);
      if (needs_credit && credits > 0) credits--;
      bits_left = {packet.pack_data(), packet.pack_header()};
      phases_left = HEADER_BITS / width;
      if (carries_data(packet.opcode)) phases_left *= 2;
      if (has_wrong_length(packet))
        link.spoiled_lengths.push_back(phases_left);
      return;
    end
  endfunction
endclass
