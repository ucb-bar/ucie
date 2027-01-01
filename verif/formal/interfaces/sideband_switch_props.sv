// Checks where a sideband switch sends each packet. The destination tables
// specify who may be named on FDI, on RDI and on the Link. A packet goes to the
// destination that it names, once and unchanged, or it is dropped and flagged.
// Every layer has one of these switches, so the layer selects the tables.

module sideband_switch_props
  import sideband_packet_pkg::*;
#(
  parameter id_t LAYER = ID_ADAPTER
) (
  input logic clk,
  input logic rst,

  // From the layer above, the layer itself and the layer below, in this order
  input logic [2:0] from_ready,
  input logic [2:0] from_valid,
  input packet_t from_bits [3],
  input logic [2:0] to_ready,
  input logic [2:0] to_valid,
  input packet_t to_bits [3],

  // One flag for each source side of a packet
  input logic [2:0] undeliverable,

  // For the Adapter, also whether the layer above offers a request for the
  // Adapter itself, and which side the delivered packet came from
  input logic for_curr_request = 1'b0,
  input logic curr_from_upper = 1'b0
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam int SIDE_UPPER = 0, SIDE_CURRENT = 1, SIDE_LOWER = 2;

  // All ports through which a packet may leave. A single port is where it must
  // go, no port means that it must be dropped, and with several it may go to
  // any of them or be dropped.
  typedef logic [2:0] ports_t;
  localparam ports_t TO_UPPER = 3'b001, TO_CURR = 3'b010,
    TO_LOWER = 3'b100, DROPPED = 3'b000, ANYWHERE = 3'b111;

  ////////////////////////
  // Destination tables //
  ////////////////////////
  // The Protocol Layer has only requests to send, for this die's registers. It
  // gets only completions, whose destination is reserved.
  // The registers of a management spoke are always this die's
  function automatic logic is_access(opcode_t opcode_value);
    return is_request(opcode_value) || is_dms(opcode_value);
  endfunction

  // Possible senders of a packet that goes from die to die, which are an
  // Adapter, a Physical Layer or a management port
  function automatic logic sender_defined(packet_t routed_packet);
    return srcid(routed_packet) inside {ID_ADAPTER, ID_PHY, ID_MANAGEMENT};
  endfunction
  function automatic ports_t from_protocol(packet_t routed_packet);
    return is_access(opcode(routed_packet)) &&
      (dstid(routed_packet) == ID_ADAPTER ||
          dstid(routed_packet) == ID_PHY) ? TO_LOWER : ANYWHERE;
  endfunction
  function automatic ports_t to_protocol(packet_t routed_packet);
    return is_completion(opcode(routed_packet)) ? TO_CURR : ANYWHERE;
  endfunction

  // One register block at the Adapter answers for this die, including the
  // Physical Layer, and refuses a request to anyone else. The Protocol Layer
  // has nothing else to send, so none of its packets goes on to RDI.
  function automatic ports_t adapter_from_fdi(packet_t routed_packet);
    return is_access(opcode(routed_packet)) ? TO_CURR : DROPPED;
  endfunction

  // Adapter's own packets are for the remote, or they answer the Protocol
  // Layer. The Adapter is responsible for building no others, and any receiver
  // of one drops it.
  function automatic ports_t from_adapter(packet_t routed_packet);
    if (is_request(opcode(routed_packet))) begin
      return dstid(routed_packet) >= ID_REMOTE_REQUEST ? TO_LOWER : ANYWHERE;
    end
    if (is_completion(opcode(routed_packet))) begin
      return dstid(routed_packet) == ID_REMOTE_ADAPTER ? TO_LOWER :
        dstid(routed_packet) == ID_PROTOCOL ? TO_UPPER : ANYWHERE;
    end
    return is_message(opcode(routed_packet)) &&
        dstid(routed_packet) == ID_REMOTE_ADAPTER ?
      TO_LOWER : ANYWHERE;
  endfunction

  // What arrives over RDI is for the Adapter, which identifies a completion by
  // its tag and answers every request, as part of the destination is reserved
  function automatic ports_t adapter_from_rdi(packet_t routed_packet);
    if (is_completion(opcode(routed_packet)) ||
        is_access(opcode(routed_packet))) begin
      return TO_CURR;
    end
    if (is_message(opcode(routed_packet))) begin
      return dstid(routed_packet) == ID_REMOTE_ADAPTER &&
          sender_defined(routed_packet) ? TO_CURR :
        DROPPED;
    end
    return ANYWHERE;
  endfunction

  // Physical Layer passes the Adapter's packets for the remote to the Link.
  // On this die only a request may name it, as "Local die terminated request",
  // which its receiver has answered before. Any other packet names no valid
  // destination.
  function automatic ports_t phy_from_rdi(packet_t routed_packet);
    if (is_access(opcode(routed_packet))) begin
      return dstid(routed_packet) >= ID_REMOTE_REQUEST ? TO_LOWER : DROPPED;
    end
    if (is_completion(opcode(routed_packet))) begin
      return dstid(routed_packet) == ID_REMOTE_ADAPTER &&
          sender_defined(routed_packet) ? TO_LOWER :
        DROPPED;
    end
    if (is_message(opcode(routed_packet))) begin
      return dstid(routed_packet) > ID_REMOTE_REQUEST &&
          sender_defined(routed_packet) ? TO_LOWER :
        DROPPED;
    end
    return ANYWHERE;
  endfunction
  function automatic ports_t from_phy(packet_t routed_packet);
    return is_message(opcode(routed_packet)) &&
        dstid(routed_packet) == ID_REMOTE_PHY ? TO_LOWER :
      ANYWHERE;
  endfunction

  // On the Link a message is for the Adapter or the Physical Layer of this die,
  // and a completion is for the Adapter, as is every request. This design never
  // agrees to management, so no module here takes a message for its gateway.
  function automatic ports_t phy_from_link(packet_t routed_packet);
    if (is_access(opcode(routed_packet))) return TO_UPPER;
    if (is_completion(opcode(routed_packet))) begin
      return dstid(routed_packet) == ID_REMOTE_ADAPTER &&
          sender_defined(routed_packet) ? TO_UPPER :
        DROPPED;
    end
    if (is_message(opcode(routed_packet))) begin
      return !sender_defined(routed_packet) ? DROPPED :
        dstid(routed_packet) == ID_REMOTE_ADAPTER ? TO_UPPER :
        dstid(routed_packet) == ID_REMOTE_PHY ? TO_CURR : DROPPED;
    end
    return ANYWHERE;
  endfunction

  ports_t allowed_ports [3];
  always_comb begin
    if (LAYER == ID_PROTOCOL) begin
      allowed_ports = '{ANYWHERE,
        from_protocol(from_bits[SIDE_CURRENT]),
            to_protocol(from_bits[SIDE_LOWER])};
    end else if (LAYER == ID_ADAPTER) begin
      allowed_ports = '{adapter_from_fdi(from_bits[SIDE_UPPER]),
      from_adapter(from_bits[SIDE_CURRENT]),
          adapter_from_rdi(from_bits[SIDE_LOWER])};
    end else begin
      allowed_ports = '{phy_from_rdi(from_bits[SIDE_UPPER]),
        from_phy(from_bits[SIDE_CURRENT]), phy_from_link(from_bits[SIDE_LOWER])};
    end
  end

  ////////////////////
  // Packet routing //
  ////////////////////
  wire [2:0] input_accepted = from_valid & from_ready;
  wire [2:0] output_accepted = to_valid & to_ready;

  // Packet from this side is on that port
  logic [2:0] input_on_output[3];
  always_comb begin
    for (int source = 0; source < 3; source++) begin
      for (int out_port = 0; out_port < 3; out_port++) begin
        input_on_output[source][out_port] = to_valid[out_port] &&
            to_bits[out_port] == from_bits[source];
      end
    end
  end

  // As many packets leave as are accepted and not dropped, so none is lost or
  // duplicated
  assert_sideband_switch_accepted_packets_forwarded_or_dropped: assert property
      (
          $countones(output_accepted) == $countones(input_accepted & ~undeliverable)
      );

  for (genvar source = 0; source < 3; source++) begin : g_from
    // No layer is above the Protocol Layer
    if (LAYER != ID_PROTOCOL || source != SIDE_UPPER) begin : g_there
      // Packet itself is on a port to which it may go
      assert_sideband_switch_packet_reaches_allowed_port: assert property (
          input_accepted[source] && !undeliverable[source] |->
              (input_on_output[source] & output_accepted &
              allowed_ports[source]) != '0
      );
    end

    // Flag is never raised for a packet that has a port to go to
    if (LAYER != ID_PROTOCOL || source == SIDE_CURRENT) begin : g_flag
      assert_sideband_switch_drop_flag_only_without_unique_port: assert property
          (
              undeliverable[source] |->
                  from_valid[source] && !$onehot(allowed_ports[source])
          );
    end
    if (LAYER != ID_PROTOCOL && source != SIDE_CURRENT) begin : g_dropped
      assert_sideband_switch_undeliverable_packet_dropped: assert property (
          from_valid[source] && allowed_ports[source] == DROPPED |->
              from_ready[source] && undeliverable[source]
      );

      // Its sender is undefined, although its destination is valid
      if (LAYER == ID_PHY || source == SIDE_LOWER) begin : g_sender
        cover_sideband_switch_undefined_sender_dropped: cover property (
            input_accepted[source] && is_message(opcode(from_bits[source])) &&
            dstid(from_bits[source]) == ID_REMOTE_ADAPTER &&
                undeliverable[source]
        );
      end
    end
  end
  if (LAYER == ID_ADAPTER) begin : g_told
    // Adapter uses this to count the requests that it has accepted
    assert_sideband_switch_local_request_reported: assert property (
        from_valid[SIDE_UPPER] |->
          for_curr_request == is_access(opcode(from_bits[SIDE_UPPER]))
    );

    // It answers a request on the side from which it arrived
    assert_sideband_switch_source_side_reported: assert property (
        output_accepted[SIDE_CURRENT] |->
        curr_from_upper ? input_accepted[SIDE_UPPER] &&
            input_on_output[SIDE_UPPER][SIDE_CURRENT] :
          input_accepted[SIDE_LOWER] &&
              input_on_output[SIDE_LOWER][SIDE_CURRENT]
    );

    cover_sideband_switch_packet_from_upper_layer: cover property (
        output_accepted[SIDE_CURRENT] && curr_from_upper &&
            from_valid[SIDE_LOWER]
    );

    cover_sideband_switch_packet_from_lower_layer: cover property (
        output_accepted[SIDE_CURRENT] && !curr_from_upper &&
            from_valid[SIDE_UPPER]
    );
  end
  for (genvar out_port = 0; out_port < 3; out_port++) begin : g_to
    if (LAYER != ID_PROTOCOL || out_port != SIDE_UPPER) begin : g_there
      // Every packet that leaves is waiting at an input
      assert_sideband_switch_no_unrequested_packet: assert property (
          to_valid[out_port] |->
              input_on_output[0][out_port] && from_valid[0] &&
              allowed_ports[0][out_port] ||
            input_on_output[1][out_port] && from_valid[1] &&
                allowed_ports[1][out_port] ||
            input_on_output[2][out_port] && from_valid[2] &&
                allowed_ports[2][out_port]
      );
    end
  end

  /////////////////
  // Arbitration //
  /////////////////
  // The routes that the tables contain
  function automatic bit is_route_used(int source, int out_port);
    if (LAYER == ID_PROTOCOL) begin
      return source == SIDE_CURRENT && out_port == SIDE_LOWER ||
          source == SIDE_LOWER && out_port == SIDE_CURRENT;
    end
    if (LAYER == ID_ADAPTER) begin
      return source == SIDE_UPPER && out_port == SIDE_CURRENT ||
          source == SIDE_LOWER && out_port == SIDE_CURRENT ||
          source == SIDE_CURRENT;
    end
    return source == SIDE_UPPER && out_port == SIDE_LOWER ||
        source == SIDE_CURRENT && out_port == SIDE_LOWER ||
        source == SIDE_LOWER;
  endfunction

  // Ports to which only one side sends. At the Adapter nothing passes
  // between FDI and RDI, so both receive only what the Adapter itself sends.
  // The Physical Layer receives only what the Link has for it.
  function automatic bit has_single_source(int out_port);
    return LAYER == ID_PROTOCOL ||
        LAYER == ID_ADAPTER && out_port != SIDE_CURRENT ||
      LAYER == ID_PHY && out_port == SIDE_CURRENT;
  endfunction

  // Two sides can compete for the same port. A waiting packet lets the other
  // side go once. A queue may offer another packet before the first is taken,
  // and that packet starts waiting anew.
  for (genvar source = 0; source < 3; source++) begin : g_waits
    for (genvar out_port = 0; out_port < 3; out_port++) begin : g_for
      if (is_route_used(source, out_port) && source != out_port) begin : g_way
        wire waits_for_port = from_valid[source] &&
            allowed_ports[source] == ports_t'(1 << out_port);
        logic other_side_served;
        packet_t offered_packet_q;
        always_ff @(posedge clk or posedge rst) begin
          if (rst) begin
            other_side_served <= 1'b0;
            offered_packet_q <= '0;
          end else begin
            other_side_served <= waits_for_port && !input_accepted[source] &&
              (output_accepted[out_port] ||
                  other_side_served && offered_packet_q == from_bits[source]);
            offered_packet_q <= from_bits[source];
          end
        end

        // Packet with no competitor is not delayed
        assert_sideband_switch_uncontended_packet_forwarded: assert property (
            waits_for_port && to_ready[out_port] |->
                input_accepted[source] || output_accepted[out_port]
        );

        cover_sideband_switch_packet_forwarded: cover property (
            input_accepted[source] && waits_for_port &&
                output_accepted[out_port]
        );
        if (has_single_source(out_port)) begin : g_alone
          // It waits for its own port and for nothing else
          assert_sideband_switch_waits_only_for_own_port: assert property (
              waits_for_port |->
                  to_valid[out_port] && from_ready[source] == to_ready[out_port]
          );
        end else begin : g_shared
          assert_sideband_switch_waiting_packet_forwarded_next: assert property
              (
                  waits_for_port && other_side_served &&
                      offered_packet_q == from_bits[source] &&
                      output_accepted[out_port] |->
                    input_accepted[source]
              );

          cover_sideband_switch_waiting_packet_forwarded_after_other: cover
              property (
                  waits_for_port && other_side_served &&
                      offered_packet_q == from_bits[source] &&
                      input_accepted[source]
              );
        end
      end
    end
  end

endmodule
