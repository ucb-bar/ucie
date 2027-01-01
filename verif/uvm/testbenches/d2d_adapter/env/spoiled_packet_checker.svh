typedef enum int {
  SpoiledPacketBadParityReported,
  SpoiledPacketParityReportHasCause,
  SpoiledPacketLostMessageReported,
  SpoiledPacketLostMessageReportHasCause,
  SpoiledPacketEndsLink,
  SpoiledPacketUndefinedMessageEndsLink,
  SpoiledPacketUnknownPacketEndsLink,
  SpoiledPacketUndefinedSenderEndsLink,
  SpoiledPacketUnusedMessageDropped
} spoiled_packet_rule_e;

// Checks packets that the Adapter has to drop. A packet with wrong parity, or
// with a source or destination that doesn't exist, has to be reported once and
// end the link. The same applies to a message or an opcode without a
// definition. A defined message that isn't used here must have no effect
class spoiled_packet_checker extends adapter_checker #(spoiled_packet_rule_e);
  uvm_analysis_imp_spoiled #(sideband_packet, spoiled_packet_checker)
      spoiled_imp;

  // State of one of the two reports, with the packets that still need a report
  // and the clocks with a report but without a packet so far. A report may show
  // before the data of its packet
  typedef struct {
    spoiled_packet_rule_e missing;
    spoiled_packet_rule_e surplus;
    sideband_packet       owed[$];
    realtime              unclaimed[$];
    int unsigned          allowed;
    bit                   is_high;
    realtime              counted_to;
  } report_s;

  // Set by the environment
  layer_link_status rdi_link;

  local report_s parity;
  local report_s route;

  localparam realtime NEVER = -1;
  local realtime last_spoiled = NEVER;

  // Packet has to end the link, until lp_linkerror shows
  local bit owes_link_error;
  local spoiled_packet_rule_e owed_rule;

  // On a narrow bus a wrong header can end the link before the data of the
  // packet has ended
  local realtime last_raised = NEVER;
  local int unsigned links;

  // Messages without a use here whose time hasn't ended
  local int unsigned open_unused;

  `uvm_component_utils(spoiled_packet_checker)

  // Messages whose MsgInfo has listed values, seen on RDI with another value
  covergroup undefined_infos with function sample(sideband_msg_e message);
    option.per_instance = 1;
    option.comment = "values of MsgInfo of the Adapter's messages";
    messages: coverpoint message {
      bins each[] = {SidebandMsgNopCrd, SidebandMsgLinkMgmtAdapter0ReqActive,
                     SidebandMsgLinkMgmtAdapter0RspActive, SidebandMsgLinkMgmtAdapter0RspPmnak,
                     SidebandMsgLinkMgmtAdapter0RspL1, SidebandMsgLinkMgmtAdapter0RspL2,
                     SidebandMsgLinkMgmtAdapter0RspLinkReset,
                     SidebandMsgLinkMgmtAdapter0RspDisable, SidebandMsgParityFeatureAck,
                     SidebandMsgParityFeatureNak, SidebandMsgAdvCapAdapter,
                     SidebandMsgFinCapAdapter,
                     SidebandMsgAdvCapCxl, SidebandMsgFinCapCxl, SidebandMsgMultiProtAdvCapAdapter,
                     SidebandMsgMultiProtFinCapAdapter};
    }
  endgroup

  // Packets over the link with a source that doesn't exist, and packets that
  // the Protocol Layer may not send
  covergroup undefined_senders with function sample(
      bit [2:0] source, bit is_answer, sideband_location_e bus);
    option.per_instance = 1;
    option.comment = "reserved srcid and packets on FDI";
    sources: coverpoint source iff (bus == SidebandLocationRdi) {
      bins each[] = {0, SidebandLayerManagementGateway, [4:7]};
    }
    answers: coverpoint is_answer;
    buses: coverpoint bus { bins each[] = {SidebandLocationRdi, SidebandLocationFdi}; }

    // Gateway may send messages
    both: cross sources, answers iff (bus == SidebandLocationRdi) {
      ignore_bins defined =
          binsof(sources) intersect {SidebandLayerManagementGateway} &&
          binsof(answers) intersect {0};
    }
    kinds: cross answers, buses;
  endgroup

  // Opcodes that no packet for this design has, by location and way of arrival
  covergroup unknown_packets with function sample(
      bit [4:0] opcode, bit had_data, sideband_location_e bus);
    option.per_instance = 1;
    option.comment = "reserved and never negotiated opcodes";
    opcodes: coverpoint opcode {
      bins reserved[] = {'b00110, 'b00111, 'b01110, 'b01111, 'b10011, 'b10100,
                         'b10101, 'b10110, 'b11010, 'b11100, 'b11101};
      bins not_negotiated[] = {SidebandOpcodeManagementWithoutData,
                               SidebandOpcodeManagementWithData,
                               SidebandOpcodePriorityPacketMore, SidebandOpcodePriorityPacketLast};
    }
    lengths: coverpoint had_data;
    buses: coverpoint bus { bins each[] = {SidebandLocationRdi, SidebandLocationFdi}; }
    both: cross opcodes, lengths, buses;
  endgroup

  // State of the link as a packet with wrong parity arrives. The link has to
  // end in each of them
  covergroup spoiled_states with function sample(logic [3:0] status,
                                                 sideband_location_e bus);
    option.per_instance = 1;
    option.comment = "RDI as a packet with a wrong parity arrives";
    states: coverpoint status {
      bins up = {StatusActive, StatusRetrain};
      bins reset = {StatusReset};
      bins linkreset = {StatusLinkReset};
      bins disabled = {StatusDisabled};
    }
    buses: coverpoint bus { bins each[] = {SidebandLocationRdi, SidebandLocationFdi}; }
    on_fdi: coverpoint status iff (bus == SidebandLocationFdi) {
      bins up = {StatusActive, StatusRetrain};
      bins reset = {StatusReset};
      bins linkreset = {StatusLinkReset};
      bins disabled = {StatusDisabled};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    spoiled_states = new();
    undefined_infos = new();
    unknown_packets = new();
    undefined_senders = new();
    spoiled_imp = new("spoiled_imp", this);
    parity.missing = SpoiledPacketBadParityReported;
    parity.surplus = SpoiledPacketParityReportHasCause;
    route.missing = SpoiledPacketLostMessageReported;
    route.surplus = SpoiledPacketLostMessageReportHasCause;
  endfunction

  virtual function string rule_name(spoiled_packet_rule_e rule);
    return rule.name();
  endfunction

  virtual function void restart();
    forget(parity);
    forget(route);
    owes_link_error = 0;
    open_unused = 0;
    links++;
  endfunction

  local function void forget(ref report_s report);
    report.owed.delete();
    report.unclaimed.delete();
    report.allowed = 0;
    report.is_high = 0;
  endfunction

  // Returns 1 if the Adapter has a reason to end the link from one of these
  // packets. A packet that arrived just as the link began to train may show its
  // effect a few clocks later
  function bit has_seen_one();
    return last_spoiled > link.link_since ||
           last_spoiled != NEVER &&
           $realtime - last_spoiled <= cfg.reaction_time();
  endfunction

  virtual function void write_spoiled(sideband_packet packet);
    if (!packet.has_bad_parity() && packet.is_unused_message() &&
        !packet.has_undefined_sender()) begin
      expect_nothing();
      return;
    end
    last_spoiled = $realtime;
    if (packet.has_bad_parity()) expect_report(parity, packet);
    else if (packet.is_unknown_packet()) allow_reports(packet);

    // PHY below has already dropped the packet, and the Adapter only has to
    // keep its requests open. The design may report it or not
    else if (packet.is_answer_of_nobody()) begin
      if (cfg.has_report_pins) route.allowed++;
      undefined_senders.sample(packet.source, 1, packet.location);
      return;
    end
    else if (is_from_nobody(packet)) begin
      expect_report(route, packet);
      undefined_senders.sample(packet.source, is_completion(packet.opcode),
                               packet.location);
    end
    else if (packet.has_undefined_destination()) expect_report(route, packet);

    // Design may choose how such a message shows in the reports
    else if (cfg.has_report_pins) route.allowed++;
    expect_link_error(packet);
  endfunction

  local function bit is_from_nobody(sideband_packet packet);
    return !packet.has_bad_parity() && !packet.is_unknown_packet() &&
           (packet.has_undefined_sender() || packet.is_misplaced());
  endfunction

  // Packet counts as one without a destination. If data follows an opcode
  // that is defined without data, that data counts as a packet of its own with
  // wrong parity
  local function void allow_reports(sideband_packet packet);
    if (!cfg.has_report_pins) return;
    route.allowed += 1 + packet.has_leftover;
    parity.allowed += packet.has_leftover;
  endfunction

  local function void expect_nothing();
    open_unused++;
    fork
      begin
        int unsigned link_then = links;
        #(cfg.reaction_time());
        if (links == link_then && open_unused != 0) begin
          open_unused--;
          `AGENT_CHECK_RULE(SpoiledPacketUnusedMessageDropped, 1, ("never reported"))
        end
      end
    join_none
  endfunction

  local function void expect_report(ref report_s report,
                                    input sideband_packet packet);
    if (!cfg.has_report_pins) return;
    count_clocks(report);

    // One more report is allowed for data that the broken header no longer
    // announces
    report.allowed += packet.has_leftover;
    foreach (report.unclaimed[i])
      if (report.unclaimed[i] >= packet.start_time) begin
        report.unclaimed.delete(i);
        `AGENT_CHECK_RULE(report.missing, 1, ("never reported"))
        return;
      end
    report.owed.push_back(packet);
    fork
      judge_later();
    join_none
  endfunction

  local task judge_later();
    int unsigned link_then = links;
    #(cfg.reaction_time());
    if (links != link_then) return;
    judge(parity);
    judge(route);
  endtask

  // Report shows for one clock for each packet
  local function void count_clocks(ref report_s report);
    if (!report.is_high) return;
    while (report.counted_to < $realtime) begin
      if (report.owed.size() == 0)
        report.unclaimed.push_back(report.counted_to);
      else begin
        void'(report.owed.pop_front());
        `AGENT_CHECK_RULE(report.missing, 1, ("never reported"))
      end
      report.counted_to += cfg.clock_period;
    end
  endfunction

  local function void judge(ref report_s report);
    count_clocks(report);
    while (report.owed.size() != 0 &&
           $realtime - report.owed[0].start_time >= cfg.reaction_time()) begin
      sideband_packet packet = report.owed.pop_front();
      `AGENT_CHECK_RULE(report.missing, 0,
                  ("expected one report of 0x%0h, actual none in %0t",
                   packet.header_seen, $realtime - packet.start_time))
    end
    while (report.unclaimed.size() != 0 &&
           $realtime - report.unclaimed[0] >= cfg.reaction_time()) begin
      realtime moment = report.unclaimed.pop_front();
      if (report.allowed != 0) report.allowed--;
      else `AGENT_CHECK_RULE(report.surplus, 0,
                  ("expected one report for each spoiled packet, actual %s",
                   $sformatf("one more at %0t", moment)))
    end
    if (report.unclaimed.size() == 0)
      `AGENT_CHECK_RULE(report.surplus, 1, ("never reported"))
  endfunction

  virtual function void note_register_event(adapter_register_event item);
    follow(parity, item.reports.parity_error);
    follow(route, item.reports.invalid_route);
  endfunction

  local function void follow(ref report_s report, input bit is_high);
    if (is_high == report.is_high) return;
    count_clocks(report);
    report.is_high = is_high;
    report.counted_to = $realtime;
    if (is_high)
      fork
        judge_later();
      join_none
  endfunction

  // "All Receivers associated with RDI and FDI must check" for wrong parity,
  // and "these errors must be mapped to Uncorrectable Internal Errors (UIE) and
  // transition RDI to LinkError state". This also applies without a link
  local function void expect_link_error(sideband_packet packet);
    bit is_link_up = is_active(link.rdi) || link.rdi == StatusRetrain;

    // If lp_linkerror is high for an earlier packet the link is already ending
    if (owes_link_error || link.rdi == StatusLinkError ||
        rdi_link.asks_linkerror ||
        !is_link_up && !packet.has_bad_parity()) return;
    owes_link_error = 1;
    if (packet.has_bad_parity()) begin
      spoiled_states.sample(link.rdi, packet.location);
      `uvm_info("spoiled", $sformatf("wrong parity with RDI in %s",
                                     status_name(link.rdi)), UVM_LOW)
    end
    if (!packet.has_bad_parity() && packet.has_undefined_info())
      undefined_infos.sample(packet.message);
    owed_rule = SpoiledPacketEndsLink;
    if (!packet.has_bad_parity() && packet.is_undefined_message())
      owed_rule = SpoiledPacketUndefinedMessageEndsLink;
    if (!packet.has_bad_parity() && packet.is_unknown_packet()) begin
      owed_rule = SpoiledPacketUnknownPacketEndsLink;
      unknown_packets.sample(packet.opcode, packet.had_data_phases,
                             packet.location);
    end
    if (is_from_nobody(packet)) owed_rule = SpoiledPacketUndefinedSenderEndsLink;
    if (last_raised >= packet.start_time) begin
      `AGENT_CHECK_RULE(owed_rule, 1, ("never reported"))
      owes_link_error = 0;
      return;
    end
    fork
      begin
        int unsigned link_then = links;
        #(cfg.reaction_time());
        if (links == link_then && owes_link_error)
          `AGENT_CHECK_RULE(owed_rule, 0,
                      ("expected lp_linkerror after 0x%0h, actual RDI in %s",
                       packet.header_seen, status_name(link.rdi)))
        owes_link_error = 0;
      end
    join_none
  endfunction

  // If the link went down for another reason, there is no link left to end
  virtual function void note_rdi_change(logic [3:0] from, layer_event item);
    if (is_link_down(link.rdi) && !is_link_down(from) &&
        link.rdi != StatusLinkError)
      owes_link_error = 0;
  endfunction

  virtual function void note_rdi_event(layer_event item);
    if (item.kind != LayerEventLinkErrorRaised) return;
    last_raised = $realtime;
    if (open_unused != 0 && !has_seen_one()) begin
      open_unused = 0;
      judge_unused_message();
    end
    if (!owes_link_error) return;
    `AGENT_CHECK_RULE(owed_rule, 1, ("never reported"))
    owes_link_error = 0;
  endfunction

  local function void judge_unused_message();
    fork
      begin
        int unsigned link_then = links;
        #(cfg.narrow_bus_time());
        if (links == link_then && !has_seen_one())
          `AGENT_CHECK_RULE(SpoiledPacketUnusedMessageDropped, 0,
                      ("expected a message without a use dropped, actual %s",
                       "lp_linkerror behind it"))
      end
    join_none
  endfunction

  protected virtual function void check_end();
    judge(parity);
    judge(route);
  endfunction
endclass
