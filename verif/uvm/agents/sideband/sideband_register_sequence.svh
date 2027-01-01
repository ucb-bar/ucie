// Remote Adapter reads and writes the design's registers until the sequence
// is done or the link goes down
class sideband_register_sequence extends sideband_base_sequence;
  rand int unsigned accesses;
  constraint a_few_accesses_c { soft accesses inside {[1:10]}; }

  // For tests in which a write must not change the design's behavior
  bit only_reads;

  // First registers of each block, instead of random addresses in a mostly
  // empty space
  bit only_near_offsets;

  // Block that every design implements, so no request is refused for its
  // block
  bit only_first_block;

  // How many requests violate a rule for their fields
  int unsigned broken_percent = 0;

  localparam bit [19:0] NEAR_OFFSETS = 20'h40;

  // Only the requests of this sequence, as other sequences may access registers
  // too. A tag may be reused before its last completion is counted.
  local int unsigned pending_by_tag[bit [4:0]];
  local int unsigned open_requests;

  `uvm_object_utils(sideband_register_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    int unsigned session = p_sequencer.link_session;
    pending_by_tag.delete();
    open_requests = 0;
    fork begin
      fork
        track_completions();
      join_none
      repeat (accesses) begin
        sideband_packet packet;
        bit [4:0] free_tag;
        p_sequencer.reserve_access(free_tag);
        if (p_sequencer.link_session != session) break;
        packet = make_request(free_tag);
        packet.location = p_sequencer.cfg.access_location;
        packet.set_route();
        if (packet.location == SidebandLocationFdi)
          packet.credit_return = happens(p_sequencer.cfg.unused_credit_percent);
        if (happens(broken_percent)) break_request(packet);
        else if (packet.location == SidebandLocationLink)
          packet.credit_return = p_sequencer.put_credit_in_request();
        pending_by_tag[free_tag]++;
        open_requests++;
        send_packet(packet);
      end
      wait (open_requests == 0 || p_sequencer.link_session != session);
      disable fork;
    end join
  endtask

  local function void break_request(sideband_packet packet);
    bit is_long = is_64_bit_request(packet.opcode);
    request_flaw_e flaw;

    // Some violations only exist for certain requests
    if (!std::randomize(flaw) with {
          flaw == RequestFlawUpperByteEnables -> !is_long;
          (flaw == RequestFlawReservedAddressBit) ->
              is_configuration_access(packet.opcode);
          (flaw == RequestFlawDmsOpcode) -> !is_configuration_access(packet.opcode);
        }) `uvm_fatal("randomize", "flaw of a request")
    case (flaw)
      RequestFlawReservedHeaderBit:  packet.error = SidebandErrorReservedFieldSet;
      RequestFlawUpperByteEnables:   packet.byte_enable[7:4] = $urandom_range('hF, 1);
      RequestFlawUnalignedAddress:   packet.address[1:0] = $urandom_range(3, 1);
      RequestFlawReservedAddressBit: packet.address[19:12] = $urandom_range('hFF, 1);
      RequestFlawPoisonedRequest:    packet.poison = 1;
      RequestFlawDmsOpcode:          packet.set_dms_opcode();
      default:                       break_route(packet, flaw);
    endcase
  endfunction

  local function void break_route(sideband_packet packet, request_flaw_e flaw);
    do packet.set_fixed_route(
        flaw == RequestFlawUndefinedSource ? $urandom : packet.source,
        flaw == RequestFlawUndefinedDestination ? $urandom : packet.destination);
    while (!packet.is_broken_request());
  endfunction

  // May be overridden to address specific registers
  protected virtual function sideband_packet make_request(bit [4:0] free_tag);
    sideband_packet packet = sideband_packet::type_id::create("packet");
    sideband_location_e bus = p_sequencer.cfg.access_location;
    if (!packet.randomize() with {
          location == bus;
          opcode inside {SidebandOpcodeMemoryRead32, SidebandOpcodeMemoryWrite32,
                         SidebandOpcodeConfigurationRead32, SidebandOpcodeConfigurationWrite32,
                         SidebandOpcodeMemoryRead64, SidebandOpcodeMemoryWrite64,
                         SidebandOpcodeConfigurationRead64, SidebandOpcodeConfigurationWrite64};
          only_near_offsets -> address[19:0] < NEAR_OFFSETS;
          only_first_block -> address[23:20] == 0;
          only_reads -> opcode inside {SidebandOpcodeMemoryRead32, SidebandOpcodeMemoryRead64,
                                       SidebandOpcodeConfigurationRead32,
                                       SidebandOpcodeConfigurationRead64};
          tag == free_tag;})
      `uvm_fatal("randomize", "register request")
    return packet;
  endfunction

  local task track_completions();
    sideband_packet packet;
    forever begin
      heard.get(packet);
      if (packet.direction == SidebandDirectionToRemote && is_completion(packet.opcode) &&
          !packet.is_stall() && pending_by_tag.exists(packet.tag) &&
          pending_by_tag[packet.tag] != 0) begin
        pending_by_tag[packet.tag]--;
        open_requests--;
      end
    end
  endtask
endclass
