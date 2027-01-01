typedef enum int {
  LaneForeignPacketLeftAlone
} lane_rule_e;

// Models the remote PHY's messages for the training. The PHY also offers these
// sideband packets to the block, which must ignore them. They use the Lane
// while the remote has no RDI message to send
class lane_traffic_model extends protocol_rule_checker #(lane_rule_e);
  virtual sideband_parallel_if sideband_parallel_vif;
  virtual sideband_parallel_if from_remote_vif;
  virtual phy_control_if control_vif;

  // Probability that a packet starts in a clock with an idle Lane
  int unsigned talk_percent = 0;

  // Percentage of register packets. Their byte enables and the end of the
  // address occupy the position of the code and subcode of a link message
  int unsigned register_percent = 0;

  // Percentage of packets with an undefined source. The Adapter or the training
  // handles those, and the block ignores them
  int unsigned undefined_source_percent = 0;

  // Percentage of register packets with zeros in the position of a message code
  // and ones in the position of the information of a Stall
  localparam int unsigned BLANK_PERCENT = 10;
  localparam bit [23:0] BLANK_ADDRESS = 24'hFFFF00;

  // Training may take some clocks for each packet
  localparam int unsigned CLOCKS_MOST = 4;

  local sideband_msg_e messages[$];
  local sideband_packet offered;

  `uvm_component_utils(lane_traffic_model)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function string rule_name(lane_rule_e rule);
    return rule.name();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual sideband_parallel_if)::get(
            this, "", "vif", sideband_parallel_vif) ||
        !uvm_config_db #(virtual sideband_parallel_if)::get(
            this, "", "from_remote_vif", from_remote_vif) ||
        !uvm_config_db #(virtual phy_control_if)::get(
            this, "", "control_vif", control_vif))
      `uvm_fatal("no_interface", "an interface is missing")
    list_messages();
  endfunction

  local function void list_messages();
    sideband_message_table table_of_all = sideband_message_table::get();
    sideband_msg_e message = message.first();
    repeat (message.num()) begin
      if (table_of_all.is_known(message) &&
          table_of_all.describe(message).layer == SidebandLayerPhy &&
          !table_of_all.is_link_management_request(message) &&
          !table_of_all.is_link_management_response(message))
        messages.push_back(message);
      message = message.next();
    end
  endfunction

  virtual task run_phase(uvm_phase phase);
    sideband_parallel_vif.sender_cb.valid <= 0;
    sideband_parallel_vif.sender_cb.packet <= 0;
    if (talk_percent == 0) return;
    forever begin
      @(sideband_parallel_vif.sender_cb);
      if (lane_is_open() && happens(talk_percent)) offer_packet();
    end
  endtask

  // Block receives nothing from the Lane before the sideband is initialized
  local function bit lane_is_open();
    return sideband_parallel_vif.reset === 0 && control_vif.sideband_is_down === 0 &&
           control_vif.ltsm_state != link_training_model::LtsmStateReset &&
           control_vif.ltsm_state != link_training_model::LtsmStateSbInit;
  endfunction

  local task offer_packet();
    offered = make_packet();
    if (happens(undefined_source_percent)) offered.error = SidebandErrorBadSource;
    sideband_parallel_vif.sender_cb.valid <= 1;
    sideband_parallel_vif.sender_cb.packet <= {carries_data(offered.opcode) ? offered.pack_data()
                                 : {$urandom, $urandom}, offered.pack_header()};
    repeat ($urandom_range(CLOCKS_MOST, 1)) begin
      @(sideband_parallel_vif.monitor_cb);
      judge();
      if (!lane_is_open()) break;
    end
    sideband_parallel_vif.sender_cb.valid <= 0;
  endtask

  // Packet of the remote for RDI has priority
  local function void judge();
    if (sideband_parallel_vif.monitor_cb.valid !== 1 ||
        sideband_parallel_vif.monitor_cb.reset !== 0 ||
        from_remote_vif.monitor_cb.valid === 1) return;
    `AGENT_CHECK_RULE(LaneForeignPacketLeftAlone, sideband_parallel_vif.monitor_cb.ready === 0,
                ("expected the block to leave %s alone, actual ready 0b%0b",
                 offered.convert2string(), sideband_parallel_vif.monitor_cb.ready))
  endfunction

  // Byte enables match the code of a request or a response. The address, or
  // a status with the reserved bits around it, can match the remaining fields
  local function sideband_packet make_register_packet();
    sideband_packet packet = sideband_packet::type_id::create("packet");
    if (!packet.randomize() with {
          !(opcode inside {SidebandOpcodeMessageWithoutData, SidebandOpcodeMessageWithData});
          byte_enable inside {1, 2};
          address[7:0] inside {'h04, 'h08, 'h0C};
        }) `uvm_fatal("randomize", "register packet")
    packet.direction = SidebandDirectionFromRemote;
    if (happens(BLANK_PERCENT)) begin
      packet.opcode = SidebandOpcodeMemoryRead32;
      packet.byte_enable = 0;
      packet.address = BLANK_ADDRESS;
    end else if ($urandom_range(1)) packet.fill_reserved_bits();
    if (is_like_link_message(packet))
      situation_log::note("register_packet_like_link_message");
    return packet;
  endfunction

  local function bit is_like_link_message(sideband_packet packet);
    bit [63:0] header = packet.pack_header();
    return header[39:32] inside {'h01, 'h04, 'h08, 'h09, 'h0A, 'h0B, 'h0C};
  endfunction

  local function sideband_packet make_packet();
    sideband_packet packet;
    int unsigned chosen = $urandom_range(messages.size() - 1);
    if (happens(register_percent)) return make_register_packet();
    packet = sideband_packet::type_id::create("packet");
    packet.location = SidebandLocationLink;
    packet.direction = SidebandDirectionFromRemote;
    packet.set_message(messages[chosen], $urandom, {$urandom, $urandom});
    if ($urandom_range(1)) packet.fill_reserved_bits();
    return packet;
  endfunction
endclass
