`uvm_analysis_imp_decl(_arriving)
`uvm_analysis_imp_decl(_leaving)

// Checks packets that the design forwards between RDI and the sideband wires.
// Each packet that leaves the design has entered it unchanged, and each packet
// that entered leaves while the link lasts.
//
// Design sends completions first, then messages, then the requests of the
// local Adapter. That is a contract of this design, because the spec defines no
// order between them. So a request may wait while the others follow each other
// with only the minimum low time between two packets. The request uses the
// first longer gap
class forwarding_checker extends uvm_component;
  uvm_analysis_imp_arriving #(sideband_packet, forwarding_checker) arriving_imp;
  uvm_analysis_imp_leaving #(sideband_packet, forwarding_checker) leaving_imp;

  sideband_direction_e direction;

  // Completions that the design generated for requests it didn't forward
  access_refusal_checker refusals;

  // Packets with an undefined destination aren't forwarded
  route_checker routes;
  early_request_watch early;

  local virtual control_if control_vif;

  int unsigned packets_forwarded;

  // Other packets may pass requests, as requests may have to wait
  typedef enum int {ForwardedKindAccessReq, ForwardedKindAccessCompletion,
      ForwardedKindLinkMessage} forwarded_kind_e;

  localparam logic [3:0] RESET_CODE = 0;
  localparam logic [3:0] SBINIT_CODE = 1;
  localparam logic [3:0] MBINIT_CODE = 2;
  localparam logic [3:0] TRAINERROR_CODE = 7;
  localparam logic [3:0] ACTIVE_CODE = 5;
  localparam logic [3:0] LINKINIT_CODE = 4;

  covergroup traffic with function sample(sideband_direction_e way,
                                          sideband_opcode_e opcode,
                                          bit is_training, bit has_passed);
    option.per_instance = 1;
    option.comment = "packets between RDI and the sideband wires";
    to: coverpoint way;
    form: coverpoint opcode {
      // Accesses to the local die, and features that this chip doesn't support
      ignore_bins never = {
          SidebandOpcodeDmsRead32, SidebandOpcodeDmsWrite32, SidebandOpcodeDmsRead64,
          SidebandOpcodeDmsWrite64,
          SidebandOpcodeManagementWithoutData, SidebandOpcodeManagementWithData,
          SidebandOpcodePriorityPacketMore,
          SidebandOpcodePriorityPacketLast};
    }
    in_training: coverpoint is_training;
    passed: coverpoint has_passed {
      option.comment = "an older one of another kind still waits";
    }
    forms: cross form, in_training;
  endgroup

  localparam realtime LONGEST_TRANSFER = 10us;

  // Gap that a request can't have used is at most the minimum low time plus
  // the delay from RDI to the first bit on the wire. The cycles are pipeline
  // stages of this design, so an additional stage requires a new value here
  localparam realtime SIDEBAND_UI = 1.25ns;
  localparam int unsigned LOW_UI = 32;
  localparam int unsigned REQUEST_STAGES = 5;
  localparam realtime REQUEST_WAY_OUT = (LOW_UI + REQUEST_STAGES) * SIDEBAND_UI;

  // With a single open request on each side, as with the mailbox, no request
  // waits for long
  bit has_single_requests;

  // End of the last packet on the design's side of the wires
  local realtime wire_end;
  local realtime longest_gap;
  local realtime longest_request;
  local int unsigned gaps_judged;

  // Delay of the design's sideband that an injected message fault adds
  local realtime sideband_delay;

  // Packets from before the link went down. The design may still send the ones
  // it had accepted until its next training starts
  local sideband_packet left_over[$];

  // Place of each packet in the order of arrival, and the youngest one of
  // each kind that left. Two equal packets can't be told apart, so the older one
  // has no place once the other has left. A reset of the design and the next
  // training clear both, so no packet is compared with one of an older link
  local int unsigned arrival_order[sideband_packet];
  local int unsigned packets_arrived;
  local sideband_packet youngest_left[forwarded_kind_e];
  local int unsigned ordered_after_end;

  local sideband_packet under_way[$];
  local realtime arrival_times[$];

  // "Sideband Transmitters are held low" in RESET, so a packet that the remote
  // sends from there may be lost. Each other packet of the remote has to be
  // delivered, also in TRAINERROR, unless the design entered RESET before it
  // could deliver the packet
  remote_link_status remote;
  local realtime remote_reset_at;
  local realtime remote_reset_over;
  local realtime last_out;

  // Time from the last bit on the wire to the last one on RDI, or from the end
  // of the previous packet on RDI. The Receiver delivers a word within 16
  // cycles of the control clock, which `assert_sld_raw_whole` proves, and RDI
  // takes 4 cycles for a packet with data. No margin is added for the logic
  // between them. The time in which the local Adapter delays lp_clk_ack is
  // excluded
  localparam int unsigned RECEIVER_CLOCKS = 16;
  localparam int unsigned RDI_CLOCKS = 4;
  localparam realtime LONGEST_WAY_UP =
      (RECEIVER_CLOCKS + RDI_CLOCKS) * logical_phy_config::CLOCK_PERIOD;
  local realtime longest_way_up;
  local virtual rdi_if rdi_vif;
  local realtime clock_waited;
  local realtime clock_request_time;
  local realtime waited_before[sideband_packet];
  local realtime waited_before_last_out;
  int unsigned sent_from_reset;

  // After a header with wrong control parity or an undefined opcode the length
  // of that packet is unknown, so the next word may be its data. After SBINIT
  // the design then forwards nothing to the local Adapter until its next RESET,
  // and the link has to end
  localparam realtime TIME_TO_END = 3us;
  local bit is_sbinit_over;
  local bit has_corrupted_header;
  local realtime header_corrupted_at;
  int unsigned after_corrupted_header;
  int unsigned lost_at_reset;

  // Completions of the local Adapter while its PHY has no sideband, which the
  // PHY may drop
  local sideband_packet may_be_dropped[$];

  // Set from a Domain Reset of the design to its next training. The remote may
  // still send packets of the old link, which the design may forward or not
  local bit has_link_ended;

  // Messages that the local Adapter sent during SBINIT, and the number of
  // messages from SBINIT and from RESET that were never delivered. Their
  // credits are checked elsewhere
  local sideband_packet droppable[$];
  local realtime last_droppable_at;
  local realtime left_sbinit_at = -1s;
  int unsigned messages_dropped;
  int unsigned messages_held_back;

  typedef enum int {HandoverMomentReset, HandoverMomentSbInit, HandoverMomentEndOfSbInit,
      HandoverMomentFirstAfterSbInit} handover_moment_e;
  local int unsigned handed_over[handover_moment_e];

  // From TRAINERROR or RESET to the end of the next SBINIT
  local bit is_link_over;
  local realtime link_end_time;

  `uvm_component_utils(forwarding_checker)

  covergroup places with function sample(handover_moment_e place);
    option.per_instance = 1;
    option.comment = "SBINIT-07, a message of the local Adapter that is sent too early";
    moment: coverpoint place;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    places = new();
    arriving_imp = new("arriving_imp", this);
    leaving_imp = new("leaving_imp", this);
    traffic = new();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "no control_if named control")
    if (!uvm_config_db #(virtual rdi_if)::get(this, "", "vif", rdi_vif))
      `uvm_fatal("missing_interface", "no rdi_if named vif")
  endfunction

  // Time of a request that waited for the sideband starts once the sideband
  // is up
  virtual task run_phase(uvm_phase phase);

    // Build with injected faults sets it after time 0
    #1ns;
    if (!uvm_config_db #(realtime)::get(this, "", "sideband_delay",
                                         sideband_delay))
      sideband_delay = 0;
    fork
      watch_link();
      if (direction == SidebandDirectionFromRemote) watch_remote();

      // No packet may follow a lost one. Before the end of SBINIT all packets
      // wait, and their times restart in the clock in which SBINIT ends
      forever begin
        #LONGEST_TRANSFER;
        @(control_vif.cb);
        if (!(control_vif.link_state inside {RESET_CODE, SBINIT_CODE})) begin
          @(control_vif.cb);
          check_age();
        end
      end
      forever begin
        wait (rdi_vif.pl_clk_req === 1 && rdi_vif.lp_clk_ack !== 1);
        clock_request_time = $realtime;
        wait (rdi_vif.pl_clk_req !== 1 || rdi_vif.lp_clk_ack === 1);
        clock_waited += $realtime - clock_request_time;
      end
      if (direction == SidebandDirectionToRemote) forever begin
        wait (control_vif.link_state inside {RESET_CODE, SBINIT_CODE});
        wait (!(control_vif.link_state inside {RESET_CODE, SBINIT_CODE}));
        foreach (arrival_times[i]) arrival_times[i] = $realtime;
      end
    join
  endtask

  local task watch_remote();
    training_state_e last = remote.state;
    forever begin
      @(remote.state);
      if (remote.state == StateReset) remote_reset_at = $realtime;
      else if (last == StateReset) remote_reset_over = $realtime;
      last = remote.state;
    end
  endtask

  local function bit was_remote_in_reset(realtime at);
    return at >= remote_reset_at &&
           (remote.state == StateReset || at < remote_reset_over);
  endfunction

  // From this point the design searches only for patterns
  local function void drop_at_reset();
    foreach (under_way[i]) begin
      realtime waited = way_up(i);
      if (waited > LONGEST_WAY_UP) begin
        `uvm_error("forwarded_packet_arrives", $sformatf(
            "expected it within %0t in TRAINERROR, actual nothing of %s",
            LONGEST_WAY_UP, under_way[i].convert2string()))
        continue;
      end
      lost_at_reset++;
      left_over.push_back(under_way[i]);
      `uvm_info("lost_at_reset_summary", $sformatf(
          "%0t before RESET and %0t after another packet, %s",
          $realtime - arrival_times[i],
          since_last_out(i) - arrival_times[i],
          under_way[i].convert2string()), UVM_LOW)
    end
    under_way.delete();
    arrival_times.delete();
  endfunction

  // Time since the packet became the next one to be delivered, without the wait
  // for the Adapter's clock
  local function realtime way_up(int unsigned place);
    realtime waited = clock_wait() - (arrival_times[place] > last_out ?
        waited_before[under_way[place]] : waited_before_last_out);
    return $realtime - since_last_out(place) - waited;
  endfunction

  local function realtime clock_wait();
    if (rdi_vif.pl_clk_req === 1 && rdi_vif.lp_clk_ack !== 1)
      return clock_waited + $realtime - clock_request_time;
    return clock_waited;
  endfunction

  local function realtime since_last_out(int unsigned place);
    return arrival_times[place] > last_out ? arrival_times[place] : last_out;
  endfunction

  // Packet that wasn't late when the link ended is no longer required to
  // arrive
  local task watch_link();
    logic [3:0] last_state;
    forever begin
      last_state = control_vif.link_state;
      @(control_vif.link_state);
      if (last_state === SBINIT_CODE) end_sbinit();
      if (control_vif.link_state === MBINIT_CODE) is_sbinit_over = 1;
      if (control_vif.link_state === RESET_CODE) begin
        is_sbinit_over = 0;
        has_corrupted_header = 0;
      end
      if (direction == SidebandDirectionFromRemote && control_vif.link_state === RESET_CODE)
        drop_at_reset();

      // No packet of the old link may appear on RDI in the new link
      if (direction == SidebandDirectionFromRemote && control_vif.link_state === LINKINIT_CODE)
        forget_left_over();
      if (!(control_vif.link_state inside {RESET_CODE, SBINIT_CODE,
                                       TRAINERROR_CODE})) is_link_over = 0;
      else if (!is_link_over) begin
        is_link_over = 1;
        link_end_time = $realtime;
      end
    end
  endtask

  local function bit has_no_sideband();
    return direction == SidebandDirectionToRemote &&
           control_vif.link_state inside {RESET_CODE, SBINIT_CODE};
  endfunction

  local function void note_place(handover_moment_e place);
    places.sample(place);
    handed_over[place]++;
  endfunction

  // Packet that arrived in the last cycle of SBINIT has to be delivered. The
  // monitor may report it directly before or after the change of the state
  local function void end_sbinit();
    if (control_vif.link_state inside {RESET_CODE, TRAINERROR_CODE}) begin
      drop_the_rest();
      return;
    end
    left_sbinit_at = $realtime;
    if (droppable.size() == 0 || last_droppable_at != $realtime) return;
    note_place(HandoverMomentEndOfSbInit);
    under_way.push_back(droppable.pop_back());
    arrival_times.push_back($realtime);
  endfunction

  // If a packet is delivered, no earlier one may still follow
  local function bit is_droppable(sideband_packet t);
    int found = find(droppable, t);
    if (found < 0) return 0;
    messages_dropped += found;
    repeat (found + 1) void'(droppable.pop_front());
    messages_held_back++;
    return 1;
  endfunction

  local function void drop_the_rest();
    messages_dropped += droppable.size();
    droppable.delete();
  endfunction

  // "While the LTSM is in the RESET state, an implementation may handle any new
  // or pending untransmitted Vendor-defined messages in an implementation
  // dependent manner. This could include dropping the message and logging an
  // error", and the same for SBINIT.
  //
  // {Nop.Crd} isn't mentioned there. It only returns a credit, and those
  // counters "are initialized to 4 on Domain Reset exit OR whenever RDI
  // transitions from Reset to Active", so dropping it has no effect. The spec
  // doesn't allow the PHY to drop any other message
  local function bit may_be_lost(sideband_packet t);
    return t.message inside {SidebandMsgVendorDefined,
                             SidebandMsgVendorDefinedWithData, SidebandMsgNopCrd};
  endfunction

  // 1 if the packet arrived before the end of SBINIT, so that the PHY may drop
  // it. That a packet from RESET must not be delivered later is a rule of this
  // design, because the spec allows the PHY to keep it
  local function bit is_too_early(sideband_packet t);
    if (!has_no_sideband() || !may_be_lost(t)) begin
      if (direction == SidebandDirectionToRemote && kind_of(t) == ForwardedKindLinkMessage) begin
        if (left_sbinit_at == $realtime) note_place(HandoverMomentEndOfSbInit);
        else if ($realtime - left_sbinit_at <
                 1.5 * logical_phy_config::CLOCK_PERIOD)
          note_place(HandoverMomentFirstAfterSbInit);
      end
      return 0;
    end
    if (control_vif.link_state === RESET_CODE) begin
      note_place(HandoverMomentReset);
      messages_dropped++;
    end else begin
      note_place(HandoverMomentSbInit);
      droppable.push_back(t);
      last_droppable_at = $realtime;
    end
    return 1;
  endfunction

  // PHY completed this request itself
  function void forget(sideband_packet request);
    int found = find(under_way, request);
    if (found < 0) return;
    under_way.delete(found);
    arrival_times.delete(found);
  endfunction

  // Last packet that the given one has to wait for, because each kind keeps
  // its order, or null
  function sideband_packet last_before(sideband_packet packet);
    sideband_packet last;
    foreach (under_way[i])
      if (kind_of(under_way[i]) == kind_of(packet)) last = under_way[i];
    return last;
  endfunction

  function bit is_under_way(sideband_packet packet);
    foreach (under_way[i]) if (under_way[i] == packet) return 1;
    return 0;
  endfunction

  // Packets for the PHY itself aren't forwarded, and the destination of a
  // packet with a wrong header is unknown. The low bits of the destination
  // aren't defined in a register request of the remote, so all of those are for
  // the Adapter
  virtual function void write_arriving(sideband_packet t);
    note_training(t);
    if (t.direction != direction || t.is_clock_pattern) return;
    if (direction == SidebandDirectionFromRemote && is_unreadable(t)) note_unreadable(t);
    if (is_for_phy(t) && !is_request_from_link(t) || is_unreadable(t) ||
        routes.is_misrouted(t)) return;
    check_age();
    arrival_order[t] = packets_arrived++;

    // Without Management Transport the PHY accepts no packet in RESET, so a
    // packet that ends there still belongs to the old link
    if (has_link_ended ||
        direction == SidebandDirectionFromRemote && control_vif.link_state === RESET_CODE) begin
      left_over.push_back(t);
      return;
    end
    if (direction == SidebandDirectionFromRemote && was_remote_in_reset(t.start_time)) begin
      sent_from_reset++;
      left_over.push_back(t);
      return;
    end
    if (early.is_early(t)) begin
      left_over.push_back(t);
      return;
    end
    if (has_corrupted_header && t.start_time >= header_corrupted_at) begin
      after_corrupted_header++;
      left_over.push_back(t);
      return;
    end
    if (is_too_early(t)) return;
    if (has_no_sideband() && is_completion(t.opcode)) begin
      may_be_dropped.push_back(t);
      return;
    end
    under_way.push_back(t);
    arrival_times.push_back($realtime);
    if (direction == SidebandDirectionFromRemote) waited_before[t] = clock_waited;
  endfunction

  // With a correct header and wrong data the length is known
  local function void note_unreadable(sideband_packet t);
    bit has_invalid_header = !is_supported_opcode(t.opcode) &&
                         !is_dms_request(t.opcode) ||
                         sideband_packet::is_header_spoiled(t.header_seen);
    uvm_event broken = uvm_event_pool::get_global(
        has_invalid_header ? "header_is_broken" : "data_is_broken");
    broken.trigger();
    if (!has_invalid_header || !is_sbinit_over || has_corrupted_header) return;
    has_corrupted_header = 1;
    header_corrupted_at = $realtime;
    fork
      judge_end();
    join_none
  endfunction

  local function bit has_ended();
    return rdi_vif.pl_state_sts === StatusLinkError || control_vif.reset !== 0 ||
           control_vif.link_state inside {TRAINERROR_CODE, RESET_CODE};
  endfunction

  local task judge_end();
    fork
      begin
        fork
          while (!has_ended()) @(rdi_vif.pl_state_sts, control_vif.reset,
                                 control_vif.link_state);
          #(TIME_TO_END);
        join_any
        disable fork;
      end
    join
    if (!has_ended())
      `uvm_error("header_parity_error_ends_link", $sformatf(
          "expected LinkError within %0t of a broken header, actual status %0h",
          TIME_TO_END, rdi_vif.pl_state_sts))
  endtask

  virtual function void write_leaving(sideband_packet t);
    int found;
    note_training(t);
    if (t.is_clock_pattern) forget_left_over();
    if (direction == SidebandDirectionToRemote && t.direction == SidebandDirectionToRemote)
      follow_wire(t);
    if (t.direction != direction || t.is_clock_pattern) return;
    follow_way_up(t);
    if (refusals != null && refusals.explains(t)) return;
    if (is_local_test(t)) return;
    judging_log::note(get_name());
    packets_forwarded++;
    found = find(under_way, t);
    if (found >= 0) begin
      check_order(found);
      note_left(under_way[found]);
      if (kind_of(t) == ForwardedKindLinkMessage) drop_the_rest();
      traffic.sample(direction, t.opcode, control_vif.link_state != ACTIVE_CODE,
                     found != 0);
      if (kind_of(t) == ForwardedKindAccessReq &&
          $realtime - arrival_times[found] > longest_request)
        longest_request = $realtime - arrival_times[found];
      under_way.delete(found);
      arrival_times.delete(found);
      return;
    end
    if (is_droppable(t)) return;
    found = find(left_over, t);
    if (found >= 0) begin
      check_order_after_end(left_over[found]);
      note_left(left_over[found]);
      left_over.delete(found);
      return;
    end
    found = find(may_be_dropped, t);
    if (found >= 0) begin
      may_be_dropped.delete(found);
      return;
    end
    `uvm_error("forwarded_packet_unchanged", $sformatf(
        "expected one of %0d packets in transmission, actual %s", under_way.size(),
        t.convert2string()))
  endfunction

  // PHY's own packets are interleaved with these
  local function void follow_way_up(sideband_packet t);
    int found = find(under_way, t);
    if (direction == SidebandDirectionFromRemote && found >= 0 &&
        way_up(found) > longest_way_up) begin
      longest_way_up = way_up(found);
      `uvm_info("path_to_active", $sformatf("%0t for %s", longest_way_up,
                                    t.convert2string()), UVM_LOW)
    end
    last_out = $realtime;
    waited_before_last_out = clock_waited;
  endfunction

  local function void follow_wire(sideband_packet t);
    foreach (under_way[i])
      if (kind_of(under_way[i]) == ForwardedKindAccessReq && !is_link_over) begin
        judge_gap(under_way[i], t.start_time - since(i));
        break;
      end
    wire_end = $realtime;
  endfunction

  // Oldest request was pending while the wire was idle for this long
  local function void judge_gap(sideband_packet request, realtime gap);
    gaps_judged++;
    if (gap > longest_gap) longest_gap = gap;
    if (gap > REQUEST_WAY_OUT + sideband_delay)
      `uvm_error("req_uses_gap", $sformatf(
          "expected a gap of at most %0t beside a request, actual %0t with %s",
          REQUEST_WAY_OUT, gap, request.convert2string()))
  endfunction

  // Start of the time in which a packet could have been sent
  local function realtime since(int unsigned place);
    return arrival_times[place] > wire_end ? arrival_times[place] : wire_end;
  endfunction

  // Packet for the Adapter also waits until the Adapter has acknowledged the
  // request for its clock
  local function realtime time_under_way(int unsigned place, realtime until_time);
    if (may_wait(under_way[place])) return until_time - since(place);
    if (direction == SidebandDirectionToRemote)
      return until_time - arrival_times[place];
    return until_time - arrival_times[place] -
           (clock_wait() - waited_before[under_way[place]]);
  endfunction

  local function bit may_wait(sideband_packet packet);
    return direction == SidebandDirectionToRemote && kind_of(packet) == ForwardedKindAccessReq &&
           !has_single_requests;
  endfunction

  // Packets of one kind keep their order. The spec has no such rule for the
  // sideband, so this is a property of this design
  local function void check_order(int found);
    for (int i = 0; i < found; i++)
      if (kind_of(under_way[i]) == kind_of(under_way[found])) begin
        `uvm_error("forwarded_in_order", $sformatf(
            "expected %s, actual %s before it", under_way[i].convert2string(),
            under_way[found].convert2string()))
        return;
      end
  endfunction

  // Packet of an ended link may be missing, but one that still leaves keeps
  // its place among those of its kind. This is a property of this design too
  local function void check_order_after_end(sideband_packet packet);
    forwarded_kind_e kind = kind_of(packet);
    if (!arrival_order.exists(packet) || !youngest_left.exists(kind)) return;
    ordered_after_end++;
    if (arrival_order[packet] < arrival_order[youngest_left[kind]])
      `uvm_error("forwarded_in_order_after_end", $sformatf(
          "expected %s before %s, actual behind it", packet.convert2string(),
          youngest_left[kind].convert2string()))
  endfunction

  local function void note_left(sideband_packet packet);
    forwarded_kind_e kind = kind_of(packet);
    foreach (left_over[i])
      if (left_over[i] != packet && left_over[i].data == packet.data &&
          left_over[i].header_seen == packet.header_seen)
        arrival_order.delete(left_over[i]);
    if (!arrival_order.exists(packet)) return;
    if (!youngest_left.exists(kind) ||
        arrival_order[packet] > arrival_order[youngest_left[kind]])
      youngest_left[kind] = packet;
  endfunction

  local function void forget_left_over();
    left_over.delete();
    forget_order();
  endfunction

  local function void forget_order();
    arrival_order.delete();
    youngest_left.delete();
  endfunction

  local function forwarded_kind_e kind_of(sideband_packet packet);
    if (is_completion(packet.opcode)) return ForwardedKindAccessCompletion;
    return is_register_request(packet.opcode) ? ForwardedKindAccessReq : ForwardedKindLinkMessage;
  endfunction

  local function int find(ref sideband_packet list[$], input sideband_packet t);
    foreach (list[i])
      if (list[i].header_seen == t.header_seen && list[i].data == t.data)
        return i;
    return -1;
  endfunction

  local function bit is_request_from_link(sideband_packet packet);
    return direction == SidebandDirectionFromRemote &&
           (is_register_request(packet.opcode) ||
            is_dms_request(packet.opcode));
  endfunction

  local function bit is_for_phy(sideband_packet packet);
    return packet.destination[1:0] == 2'(SidebandLayerPhy);
  endfunction

  // PHY sends its own packets in both directions. A packet from the
  // remote's PHY has the same source, but must not reach the Adapter. The
  // design sends no register request, so such a request was received over the
  // link
  local function bit is_local_test(sideband_packet packet);
    return packet.source == SidebandLayerPhy &&
           !is_register_request(packet.opcode) &&
           (direction == SidebandDirectionToRemote || !is_for_phy(packet));
  endfunction

  local function void note_training(sideband_packet t);
    if (t.is_clock_pattern && t.direction == SidebandDirectionToRemote) has_link_ended = 0;
  endfunction

  function void remove_remote_die();
    forget_link();
    forget_order();
    has_link_ended = 1;
  endfunction

  // Packets that the local Adapter sent to an old link don't have to arrive,
  // but earlier late ones do
  function void lose_link();
    if (direction == SidebandDirectionFromRemote) check_age();
    else forget_link();
  endfunction

  local function void forget_link();
    void'(report_late());
    left_over = {left_over, under_way};
    may_be_dropped.delete();
    drop_the_rest();
    under_way.delete();
    arrival_times.delete();
  endfunction

  function void check_age();
    if (report_late()) forget_link();
  endfunction

  local function bit report_late();
    realtime last = is_link_over ? link_end_time : $realtime;
    foreach (arrival_times[i])
      if (time_under_way(i, last) > LONGEST_TRANSFER &&
          !(has_no_sideband() && is_register_request(under_way[i].opcode)))
      begin
        `uvm_error("forwarded_packet_arrives", $sformatf(
            "expected it within %0t, actual nothing of %s", LONGEST_TRANSFER,
            under_way[i].convert2string()))
        arrival_times.delete();
        return 1;
      end
    return 0;
  endfunction

  // Lost packet often stops the link and thereby the test
  virtual function void pre_abort();
    super.pre_abort();
    check_age();
  endfunction

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    check_age();
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("packets_forwarded_summary", $sformatf(
        {"%0d packets %s, a request took %0t at most, and %0d gaps beside one ",
         "were %0t at most"}, packets_forwarded, direction.name(),
        longest_request, gaps_judged, longest_gap), UVM_LOW)
    if (direction == SidebandDirectionFromRemote)
      `uvm_info("message_from_previous_link", $sformatf(
          {"%0d packets of a remote in RESET, %0d lost when the design entered RESET, ",
           "the longest delay to RDI was %0t of %0t, %0d after a broken header"},
          sent_from_reset, lost_at_reset, longest_way_up, LONGEST_WAY_UP,
          after_corrupted_header), UVM_LOW)
    `uvm_info("ordered_after_end_summary", $sformatf(
        "%0d packets left after one of their kind on an ended link",
        ordered_after_end), UVM_LOW)
    drop_the_rest();
    if (messages_dropped + messages_held_back > 0)
      `uvm_info("request_dropped_too_early", $sformatf(
          {"%0d messages of the local Adapter from RESET or SBINIT dropped, and %0d from ",
           "there came out"}, messages_dropped, messages_held_back), UVM_LOW)
    foreach (handed_over[place])
      `uvm_info("handover_done", $sformatf("%0d %s", handed_over[place],
                                         place.name()), UVM_LOW)
  endfunction
endclass
