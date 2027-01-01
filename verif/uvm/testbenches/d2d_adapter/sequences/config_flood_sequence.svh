// Sends more register requests than the receiver gave credits for, without a
// gap, so that some find its buffer full. More are open than there are tags, so
// an answer can belong to any request with its tag, and these have to be equal
class config_flood_sequence extends layer_base_sequence;
  localparam int unsigned REQUESTS = 8 * CONFIG_CREDITS_MAX;

  // First register never changes. The data of the mailbox is the value that
  // software wrote. A write to a word without a register has no effect,
  // whatever its data
  typedef enum int {KindReadsFirstRegister, KindReadsMailboxData, KindWritesNowhere} kind_e;

  localparam int unsigned BLOCK_BYTES = 'h2000;
  localparam int unsigned TAGS = 32;

  // Rules that the flood itself breaks. More requests are open than there are
  // tags, and some of them get neither an answer nor their credit back
  static const string SIDE_EFFECTS[] = '{
      "fdi_layer_config_credit_available", "fdi_layer_config_credits_within_advertised",
      "rdi_layer_config_credit_available", "rdi_layer_config_credits_within_advertised",
      "fdi_layer_config_credits_all_returned", "rdi_layer_config_credits_all_returned",
      "fdi_sideband_link_tag_unique", "fdi_sideband_link_completion_has_request",
      "sideband_link_tag_unique", "sideband_link_register_credit_available",
      "sideband_link_completion_has_request",
      "register_access_local_completion_has_request",
      "register_access_remote_completion_has_request",
      "register_access_training_access_answered", "register_access_completed"};

  int unsigned requests = REQUESTS;
  link_register_model model;

  // Refusal returns the whole header, with the parity of the data
  local sideband_packet requests_by_tag[TAGS];

  // Number of requests that were sent
  int unsigned sent;

  `uvm_object_utils(config_flood_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    layer_seq_item items[$];
    foreach (requests_by_tag[i]) requests_by_tag[i] = make_request(i);
    for (int unsigned i = 0; i < requests; i++) begin
      layer_seq_item item = make_item(LayerOperationSendConfig);
      if (!$cast(item.packet, requests_by_tag[i % TAGS].clone()))
        `uvm_fatal("clone", "not a packet")
      item.error = LayerErrorConfigWithoutCredit;
      items.push_back(item);
      give(item);
    end
    foreach (items[i]) begin
      items[i].wait_finished();
      sent += !items[i].was_aborted;
    end
  endtask

  // Answer to a long read takes longer than the read, so with enough of
  // them the answers accumulate as well
  local function kind_e pick_kind();
    kind_e kind;
    if (!std::randomize(kind) with {
          kind dist {KindReadsFirstRegister := 1, KindReadsMailboxData := 4,
                     KindWritesNowhere := 2};
        }) `uvm_fatal("randomize", "kind of a request")
    return kind;
  endfunction

  local function sideband_packet make_request(bit [4:0] next_tag);
    sideband_packet packet = sideband_packet::type_id::create("packet");
    sideband_location_e bus = p_sequencer.cfg.config_location;
    kind_e kind = pick_kind();
    bit [23:0] target = pick_target(kind);
    sideband_opcode_e wanted;
    case (kind)
      KindReadsMailboxData: wanted = SidebandOpcodeMemoryRead64;
      KindWritesNowhere:    wanted = SidebandOpcodeMemoryWrite64;
      default:              wanted = SidebandOpcodeMemoryRead32;
    endcase
    if (!packet.randomize() with {
          location == bus;
          opcode == wanted;
          address == target;
          kind == KindReadsFirstRegister -> byte_enable == 8'h0F;
          kind == KindReadsMailboxData -> byte_enable == 8'hFF;
          poison == 0;
          credit_return == 0;
          tag == next_tag;
        }) `uvm_fatal("randomize", "request of a flood")
    packet.set_route();
    return packet;
  endfunction

  local function bit [23:0] pick_target(kind_e kind);
    bit is_configuration;
    bit [register_bus_types_pkg::ADDRESS_BITS-1:0] address;
    if (kind == KindReadsFirstRegister) return 0;
    address = model.mailbox_data_low.get_address();
    if (kind == KindWritesNowhere)
      do address = model.block_base[0] + ($urandom_range(BLOCK_BYTES - 1) & ~7);
      while (model.find(address) != null || model.find(address + 4) != null);
    return model.sideband_address(address, is_configuration);
  endfunction
endclass
