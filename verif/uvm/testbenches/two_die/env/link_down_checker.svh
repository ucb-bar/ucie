// Checks the behavior of one die when software takes the link down. The
// Adapters agree on LinkReset or Disabled first and the Physical Layers after
// them. Disabled has priority if the dies request different states. A LinkError
// must not occur unless software starts a training on a link that is up.
class link_down_checker extends uvm_component;
  localparam string   NEW_TRAINING   = "SBINIT done req";
  localparam string   AFTER_DISABLED = "after the Adapters agreed on Disabled";

  // Low bits between two packets that are sent back to back
  localparam realtime LEAST_GAP    = 32 * 1250ps;

  uvm_analysis_imp_packet_out #(sb_packet, link_down_checker)
    packet_out_export;
  uvm_analysis_imp_packet_in #(sb_packet, link_down_checker)
    packet_in_export;

  // Entries of this die into each of the two states
  int unsigned downs [link_down_e];

  // LinkErrors requested by this die, and whether they are allowed
  int unsigned link_errors;
  bit          link_error_ok;

  // Test drives the next request on RDI in place of this die
  bit          bench_asks;

  // Test holds a request of this die's Adapter back on the wires
  bit          bench_delays;

  // Request that races with the start of a training can be sent before the
  // link is up, when the Adapters can't agree yet
  bit in_race;

  // Test sends Stalls in place of this die. The die itself isn't a Retimer,
  // so a Stall that it sends is an illegal answer.
  bit bench_stalls;

  // Link was active when this die last requested the remote's Physical
  // Layer to go down
  bit asked_on_link;

  // Shows when the Adapter passed its requests on
  virtual phy_log_if phy_log_vif;
  virtual fdi_if     fdi_vif;

  // Messages that this die sent since the Physical Layers last agreed
  int unsigned sent_since;

  // Requests of this die's Adapter whose first bit was sent with the link up
  // and whose last bit was sent with it down
  int unsigned across_the_end;

  // Requests that waited behind other packets and were sent with the link down
  int unsigned waited;

  local link_down_e adapter;
  local link_down_e physical;

  // Adapters have agreed on LinkReset on this link. Disabled can still
  // follow until the Physical Layer enters the state.
  local bit         reset_agreed;

  // Each packet since the link was active was sent directly after the previous
  // one. The first of them that is too late may therefore have waited in the
  // queue since then.
  local bit      in_queue;
  local realtime last_end;

  // End of the answer that took the active link down
  local realtime    went_down;

  // Indexed by direction, since an answer in each makes the link active
  local bit      answered;
  local bit      got_answer;
  local realtime last_request [link_down_e];

  // Requests for LinkReset on this link, and whether the last one came after
  // the agreement on Disabled and still waits for a result
  local int unsigned resets_asked;
  local bit          late_reset;

  // Last request received for each layer that hasn't been answered yet
  local link_down_e adapter_asked;
  local link_down_e physical_asked;

  `uvm_component_utils(link_down_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    packet_out_export = new("packet_out_export", this);
    packet_in_export  = new("packet_in_export", this);
  endfunction

  // This die sent its answer, but the test holds it back from the remote
  function void note_held_answer();
    answered = 1;
    come_up();
  endfunction

  // The same for the answer of its Adapter
  function void note_lost_answer(link_down_e kind);
    adapter_asked = LinkDownStays;
    agree(kind);
  endfunction

  function bit link_active();
    return answered && got_answer;
  endfunction

  function void write_packet_out(sb_packet packet);
    link_down_e kind;
    sent_since++;
    in_queue = link_active() ||
               in_queue && packet.start_time - last_end < 1.05 * LEAST_GAP;
    last_end = $realtime;
    if (!packet.is_message()) return;
    if (packet.is_stall() && bench_stalls) return;
    kind = kind_of(packet);
    case (layer_of(packet))
      NEW_TRAINING: start_over();
      "LinkMgmt.RDI.Rsp.Active": begin
        answered = 1;
        come_up();
      end
      "LinkMgmt.RDI.Req.LinkError": begin
        link_errors++;
        if (!link_error_ok)
          `uvm_error("link_error_unasked", "expected no request for LinkError")
      end

      // Request counts from its first bit, as the die can't cancel a packet
      // that is already on the wires
      "LinkMgmt.Adapter0.Req": begin
        bit began_up = !link_active() && physical != LinkDownStays &&
                       packet.start_time < went_down;
        bit queued   = link_active() || in_queue && handed_over(kind);
        bit is_late  = kind == LinkDownReset && adapter == LinkDownDisabled;
        bit excused  = is_late && resets_asked == 0 && passed_before_disabled();
        resets_asked += kind == LinkDownReset;
        expect_that(queued || bench_delays || began_up, packet,
                    "with the link down");
        across_the_end += began_up && !queued && !bench_delays;
        waited         += queued && !link_active() && !bench_delays && !began_up;
        last_request[kind] = packet.start_time;
        if (excused) fork
          judge_late_reset(packet);
        join_none
        else expect_that(!is_late, packet, AFTER_DISABLED);
      end
      "LinkMgmt.Adapter0.Rsp": begin
        expect_that(adapter_asked == kind, packet, "without its request");
        adapter_asked = LinkDownStays;
        agree(kind);
      end
      "LinkMgmt.RDI.Req": begin
        asked_on_link = link_active();
        expect_that(adapter == kind || kind == LinkDownReset && reset_agreed ||
                    in_race && !link_active() || bench_asks,
                    packet, "before the Adapters agreed");
        bench_asks = 0;
      end
      "LinkMgmt.RDI.Rsp": begin
        expect_that(physical_asked == kind, packet, "without its request");
        physical_asked = LinkDownStays;
        go_down(kind);
      end
      default: ;
    endcase
  endfunction

  // Other packets can delay a request only if the Adapter passed it on in time,
  // before its own RDI was down
  local function bit handed_over(link_down_e kind);
    realtime at = kind == LinkDownReset ? phy_log_vif.asked_reset_at :
                                       phy_log_vif.asked_disable_at;
    return at > (last_request.exists(kind) ? last_request[kind] : 0);
  endfunction

  // Adapter itself sent the request, and its FDI didn't show Disabled yet
  local function bit passed_before_disabled();
    return handed_over(LinkDownReset) &&
           (fdi_vif.state_sts !== FdiStateDisabled ||
            phy_log_vif.asked_reset_at < fdi_vif.last_move);
  endfunction

  // Adapter of the design still passes on a request for LinkReset after its
  // answer to Disable. This is a known limit only if the die then enters
  // Disabled, on RDI as well as on FDI.
  local task judge_late_reset(sb_packet packet);
    late_reset = 1;
    while (!is_down(fdi_vif.state_sts) || !is_down(phy_log_vif.rdi_state))
      @(negedge phy_log_vif.clock);
    late_reset = 0;
    expect_that(fdi_vif.state_sts === FdiStateDisabled &&
                phy_log_vif.rdi_state === FdiStateDisabled, packet, AFTER_DISABLED);
    if (fdi_vif.state_sts === FdiStateDisabled &&
        phy_log_vif.rdi_state === FdiStateDisabled)
      `uvm_info("known_limit", "link_reset_asked_after_disabled", UVM_NONE)
  endtask

  local function bit is_down(logic [3:0] state);
    return !(state inside {FdiStateActive, FdiStatePmnak, FdiStateRetrain});
  endfunction

  function void check_phase(uvm_phase phase);
    if (late_reset)
      `uvm_error("down_order", $sformatf(
        "expected Disabled after a late request for LinkReset, FDI is in 0x%0h",
        fdi_vif.state_sts))
  endfunction

  function void write_packet_in(sb_packet packet);
    link_down_e kind;
    if (!packet.is_message() || packet.is_stall()) return;
    kind = kind_of(packet);
    case (layer_of(packet))
      NEW_TRAINING: start_over();
      "LinkMgmt.RDI.Rsp.Active": begin
        got_answer = 1;
        come_up();
      end
      "LinkMgmt.Adapter0.Req": adapter_asked = kind;
      "LinkMgmt.Adapter0.Rsp": agree(kind);
      "LinkMgmt.RDI.Req":      physical_asked = kind;
      "LinkMgmt.RDI.Rsp":      go_down(kind);
      default: ;
    endcase
  endfunction

  // Reset or a failed training ends a link without a message, so the next
  // training is the first sign that none of its requests is pending
  local function void start_over();
    answered       = 0;
    got_answer     = 0;
    adapter        = LinkDownStays;
    reset_agreed   = 0;
    physical       = LinkDownStays;
    adapter_asked  = LinkDownStays;
    physical_asked = LinkDownStays;
    resets_asked   = 0;
  endfunction

  // Only a new link takes the two layers out of the state that they agreed on
  local function void come_up();
    if (!link_active()) return;
    resets_asked = 0;
    adapter      = LinkDownStays;
    reset_agreed = 0;
    physical     = LinkDownStays;
  endfunction

  // Disabled remains, whichever answer to an earlier request still arrives
  local function void agree(link_down_e kind);
    if (kind == LinkDownReset) reset_agreed = 1;
    if (adapter != LinkDownDisabled) adapter = kind;
  endfunction

  local function void go_down(link_down_e kind);
    if (link_active()) went_down = $realtime;
    sent_since = 0;
    answered   = 0;
    got_answer = 0;
    if (physical == kind) return;
    physical = kind;
    downs[kind]++;
  endfunction

  local function void expect_that(bit passes, sb_packet packet, string otherwise);
    if (!passes)
      `uvm_error("down_order", $sformatf("expected no %s %s",
                                         packet.msg_name(), otherwise))
  endfunction

  // Returns the message without the name of the state, or all of it if it
  // contains neither of the two names
  local static function string layer_of(sb_packet packet);
    string name = packet.msg_name();
    string tail;
    if (kind_of(packet) == LinkDownStays) return name;
    tail = kind_of(packet) == LinkDownReset ? ".LinkReset" : ".Disable";
    return name.substr(0, name.len() - tail.len() - 1);
  endfunction

  local static function link_down_e kind_of(sb_packet packet);
    case (packet.msg_name())
      "LinkMgmt.Adapter0.Req.LinkReset", "LinkMgmt.Adapter0.Rsp.LinkReset",
      "LinkMgmt.RDI.Req.LinkReset", "LinkMgmt.RDI.Rsp.LinkReset":
        return LinkDownReset;
      "LinkMgmt.Adapter0.Req.Disable", "LinkMgmt.Adapter0.Rsp.Disable",
      "LinkMgmt.RDI.Req.Disable", "LinkMgmt.RDI.Rsp.Disable":
        return LinkDownDisabled;
      default: return LinkDownStays;
    endcase
  endfunction

  function void report_phase(uvm_phase phase);
    if (downs.size() > 0)
      `uvm_info("link_down_states", $sformatf(
        "went into LinkReset %0d times and into Disabled %0d times",
        count(LinkDownReset), count(LinkDownDisabled)), UVM_LOW)
    if (waited > 0)
      `uvm_info("link_down_waited", $sformatf(
        "%0d requests of the Adapter waited correctly and were sent with the link down",
        waited), UVM_LOW)
    if (downs.size() > 0)
      `uvm_info("link_down_last_clock", $sformatf(
        {"%0d requests of the Adapter appeared one clock after the new state ",
         "of RDI"}, phy_log_vif.decided_last), UVM_LOW)
    if (across_the_end > 0)
      `uvm_info("link_down_requests", $sformatf(
        {"%0d requests of the Adapter began with the link up and ended with it ",
         "down"}, across_the_end), UVM_LOW)
  endfunction

  // No message shows a step from LinkReset to Disabled, as the link is already
  // down, so FDI and RDI of the die both have to show it.
  function bit moved_on_to_disabled();
    return physical == LinkDownReset && adapter == LinkDownDisabled &&
           fdi_vif.state_sts === FdiStateDisabled &&
           phy_log_vif.rdi_state === FdiStateDisabled;
  endfunction

  function int unsigned count(link_down_e kind);
    return downs.exists(kind) ? downs[kind] : 0;
  endfunction
endclass
