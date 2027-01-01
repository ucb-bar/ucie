typedef enum int {
  ProtocolErrorLinkErrorForwarded,
  ProtocolErrorLinkErrorHeld,
  ProtocolErrorLinkErrorShownWhileRequested,
  ProtocolErrorLinkErrorHasCause,
  ProtocolErrorBadPacketEndsInLinkError,
  ProtocolErrorBadHeaderEndsInLinkErrorImmediately,
  ProtocolErrorNoPacketSent,
  ProtocolErrorNoCreditReturned
} protocol_error_rule_e;

// Checks the causes of lp_linkerror, and how the block handles packets without
// a request
class protocol_error_checker extends protocol_checker #(protocol_error_rule_e);
  `uvm_component_utils(protocol_error_checker)

  uvm_analysis_imp #(sideband_packet, protocol_error_checker) packet_imp;

  // Requested outside LinkError without a response yet. A pulse is sufficient.
  local bit is_asked;
  local bit bad_packet_waits;

  // User has requested LinkError since the last rise of lp_linkerror
  local bit was_asked;

  // Arrival times of the corrupted packets. Each may cause one rise of
  // lp_linkerror.
  local realtime bad_packets[$];
  local logic [3:0] status;

  // Header on pl_cfg during its transfer. The design refuses a corrupted
  // one immediately, before any data.
  local bit [HEADER_BITS-1:0] header;
  local int unsigned header_bits;
  local int unsigned data_bits;

  // Header since the last gap was corrupted, so the framing is unreliable
  local bit is_lost;
  local bit has_unknown_length;

  // Header with wrong parity doesn't reliably indicate where the next packet
  // starts. A bad header found by its length may therefore lead to
  // lp_linkerror, but doesn't have to.
  local bit is_rise_allowed;
  local realtime allowed_since;
  local int unsigned allowances_used;

  // Remaining clocks in which lp_linkerror has to follow such a header. The
  // limit of two clocks describes this block. The spec has no limit, so a
  // slower design would be compliant, and no other component may depend on the
  // value.
  local int unsigned due;
  localparam int unsigned CLOCKS_TO_FOLLOW = 2;

  // Indexed by the state in which the last phase arrived, for a test that needs
  // a certain state
  local int unsigned bad_completions[logic [3:0]];

  function new(string name, uvm_component parent);
    super.new(name, parent);
    packet_imp = new("packet_imp", this);
  endfunction

  virtual function string rule_name(protocol_error_rule_e rule);
    return rule.name();
  endfunction

  virtual function void restart();
    super.restart();
    is_asked = 0;
    bad_packet_waits = 0;
    was_asked = 0;
    bad_packets.delete();
    status = StatusReset;
    header_bits = 0;
    data_bits = 0;
    is_lost = 0;
    has_unknown_length = 0;
    is_rise_allowed = 0;
    due = 0;
  endfunction

  function int unsigned bad_completions_in(state_status_e state);
    return bad_completions.exists(state) ? bad_completions[state] : 0;
  endfunction

  // Adapter only sends completions on pl_cfg, so any other packet is
  // illegal
  local function bit is_good_header(bit [HEADER_BITS-1:0] header);
    return header[HEADER_BITS-2] == ^header[HEADER_BITS-3:0] &&
           is_completion(header[4:0]);
  endfunction

  // Gap ends a packet that isn't complete, and makes the framing reliable
  local function void take_phase(protocol_pins_s now);
    if (now.fdi.pl_cfg_vld !== 1) begin
      is_lost = 0;
      has_unknown_length = 0;
      header_bits = 0;
      data_bits = 0;
      return;
    end
    if (has_unknown_length) return;
    if (data_bits > 0) begin
      data_bits -= cfg.m_fdi_agent_cfg.config_width;
      return;
    end
    for (int unsigned i = 0; i < cfg.m_fdi_agent_cfg.config_width; i++)
      header[header_bits+i] = now.fdi.pl_cfg[i];
    header_bits += cfg.m_fdi_agent_cfg.config_width;
    if (header_bits < HEADER_BITS) return;
    header_bits = 0;
    if (carries_data(header[4:0])) data_bits = DATA_BITS;
    if (is_good_header(header)) return;
    if (!is_defined_opcode(header[4:0])) has_unknown_length = 1;
    if (is_lost) begin
      is_rise_allowed = 1;
      allowed_since = $realtime;
      return;
    end
    is_lost = 1;
    bad_packets.push_back($realtime);
    if (is_completion(header[4:0])) bad_completions[status]++;
    if (status != StatusLinkError && !now.fdi.lp_linkerror) begin
      bad_packet_waits = 1;

      // lp_linkerror can't be asserted in the clock of the last phase
      due = CLOCKS_TO_FOLLOW;
    end
  endfunction

  local function int unsigned clocks_since(realtime moment);
    return $rtoi(($realtime - moment) / cfg.clock_period + 0.5);
  endfunction

  // Consumes the cause of this rise of lp_linkerror. Without a gap the next bad
  // packet may be complete before the rise for the previous one, so a recent
  // packet is kept for a separate rise.
  local function bit take_cause();
    if (bad_packets.size() > 0) begin
      void'(bad_packets.pop_front());
      while (bad_packets.size() > 0 &&
             clocks_since(bad_packets[0]) >= CLOCKS_TO_FOLLOW)
        void'(bad_packets.pop_front());
      return 1;
    end
    if (was_asked) return 1;
    if (!is_rise_allowed || clocks_since(allowed_since) > CLOCKS_TO_FOLLOW)
      return 0;
    is_rise_allowed = 0;
    allowances_used++;
    return 1;
  endfunction

  // Corrupted header is checked at the pins, so only the data parity remains
  // to be checked here. Missing data counts as 0.
  virtual function void write(sideband_packet packet);
    bit is_bad;
    if (packet.direction != SidebandDirectionFromRemote) return;
    is_bad = is_good_header(packet.header_seen) &&
             packet.data_parity != ^packet.data;
    void'(evaluate(ProtocolErrorNoCreditReturned, 1));
    if (!is_bad) return;
    bad_packets.push_back($realtime);
    bad_completions[status]++;
    if (status != StatusLinkError) bad_packet_waits = 1;
  endfunction

  virtual function void check_clock(protocol_pins_s past, protocol_pins_s now);
    bit is_down = now.fdi.pl_state_sts == StatusLinkError;
    bit asks_now = asks(now.user, UserRequestLinkError);
    status = now.fdi.pl_state_sts;
    if (due > 0) begin
      due--;

      // In LinkError no further request is needed
      if (is_down && !now.fdi.lp_linkerror) due = 0;
      else if (now.fdi.lp_linkerror || due == 0) begin
        `AGENT_CHECK_RULE(ProtocolErrorBadHeaderEndsInLinkErrorImmediately,
                    now.fdi.lp_linkerror,
                    ("expected lp_linkerror within %0d clocks of a bad header",
                     CLOCKS_TO_FOLLOW))
        due = 0;
      end
    end
    take_phase(now);
    if (asks_now) was_asked = 1;
    if (asks_now && !is_down) is_asked = 1;
    `AGENT_CHECK_RULE(ProtocolErrorNoPacketSent, !now.fdi.lp_cfg_vld,
                ("expected lp_cfg_vld 0 without a register port, actual 1"))
    if (now.fdi.lp_cfg_crd)
      `AGENT_CHECK_RULE(ProtocolErrorNoCreditReturned, 0,
                  ("expected lp_cfg_crd 0 as completions take none, actual 1"))
    if (now.fdi.lp_linkerror && !past.fdi.lp_linkerror) begin
      bit has_cause = take_cause();
      `AGENT_CHECK_RULE(ProtocolErrorLinkErrorHasCause, has_cause,
                  ("expected lp_linkerror only for the user or a bad packet"))
      was_asked = asks_now;
    end
    if (past.fdi.lp_linkerror && asks(past.user, UserRequestLinkError) && asks_now)
      `AGENT_CHECK_RULE(ProtocolErrorLinkErrorHeld, now.fdi.lp_linkerror,
                  ("expected lp_linkerror 1 while the user requests it, actual 0"))

    // LinkError caused by the Adapter is not a response of the block
    await(ProtocolErrorLinkErrorForwarded, is_asked && !is_down, now.fdi.lp_linkerror,
          "lp_linkerror for the user");
    await(ProtocolErrorLinkErrorShownWhileRequested, is_down && asks_now,
          now.fdi.lp_linkerror, "lp_linkerror 1 in LinkError for the user");
    await(ProtocolErrorBadPacketEndsInLinkError, bad_packet_waits && !is_down,
          now.fdi.lp_linkerror, "lp_linkerror for a bad packet");
    if (now.fdi.lp_linkerror || is_down) begin
      is_asked = 0;
      bad_packet_waits = 0;
    end
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("allowance", $sformatf(
        "lp_linkerror for a bad header after a corrupted one %0d",
        allowances_used), UVM_LOW)
  endfunction
endclass
