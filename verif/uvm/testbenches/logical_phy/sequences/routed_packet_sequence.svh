// Sends one message or completion with a route that the test selects
class routed_packet_sequence extends sideband_base_sequence;
  bit sends_completion;
  sideband_msg_e message;
  bit [2:0] source;
  bit [2:0] destination;

  localparam int unsigned COMPLETION_PERCENT = 40;

  `uvm_object_utils(routed_packet_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  // Either the source or the destination is undefined
  function void draw_route(bit is_from_above);
    bit [2:0] layer = sends_completion ? SidebandLayerAdapter : SidebandLayerPhy;
    source = is_from_above ? SidebandLayerAdapter : layer;
    destination = layer | 3'b100;
    if ($urandom_range(1)) destination = $urandom_range(3);
    else
      do source = $urandom; while (source inside {[1:3]});
  endfunction

  // Each of these requests would have an effect on a link that is up
  static const sideband_msg_e ENDS_ACTIVE[] = '{
      SidebandMsgLinkMgmtRdiReqRetrain, SidebandMsgLinkMgmtRdiReqLinkReset,
      SidebandMsgLinkMgmtRdiReqDisable, SidebandMsgLinkMgmtRdiReqLinkError,
      SidebandMsgTrainErrorEntryReq};

  function void draw(bit is_from_above);
    sends_completion = happens(COMPLETION_PERCENT);
    message = ENDS_ACTIVE[$urandom_range(ENDS_ACTIVE.size() - 1)];
    draw_route(is_from_above);
  endfunction

  // Used by a test that sends such packets on purpose. route_checker checks
  // those of the design
  static function void allow_invalid_routes();
    expected_fault_catcher::allow("sideband_packet_source_legal", "");
    expected_fault_catcher::allow("sideband_packet_destination_legal", "");
  endfunction

  virtual task body();
    sideband_packet packet = make_message(message);
    if (sends_completion &&
        !packet.randomize() with {opcode inside {SidebandOpcodeCompletionWithoutData,
                                                 SidebandOpcodeCompletionWith32Data,
                                                 SidebandOpcodeCompletionWith64Data};})
      `uvm_fatal("randomize_failed", "completion")
    packet.credit_return = 0;
    packet.set_fixed_route(source, destination);
    send_packet(packet);
  endtask
endclass
