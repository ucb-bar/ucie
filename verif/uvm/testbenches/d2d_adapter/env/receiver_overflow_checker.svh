typedef enum int {
  ReceiverOverflowKindNamed,
  ReceiverOverflowEndsLink,
  ReceiverOverflowSignaled
} receiver_overflow_rule_e;

// The two sideband buffers of the Adapter, in the encoding of Header Log 2
typedef enum bit [2:0] {
  OverflowKindNone = 3'b000,
  OverflowKindFdiBuffer = 3'b011,
  OverflowKindRdiBuffer = 3'b100
} overflow_kind_e;

// Checks the overflow of the Adapter's sideband buffers by a sender that sends
// without credits. If a request never gets an answer it was lost, and this has
// to be logged, end the link and reach the Protocol Layer. While both senders
// respect their credits no overflow may be reported
class receiver_overflow_checker extends
    adapter_checker #(receiver_overflow_rule_e);
  typedef bit [link_register::WORD_BITS-1:0] word_t;

  // Spec has no limit for the time of an answer, so this one is ours
  localparam realtime SILENCE = 5us;
  localparam int unsigned HEAD_START = 4;

  uvm_analysis_imp_bus #(register_bus_item, receiver_overflow_checker) bus_imp;
  link_register_model model;
  register_value_checker value_checker;
  link_status_checker status_checker;
  link_hierarchy_checker hierarchy_checker;
  layer_config_checker buses[overflow_kind_e];
  layer_role_e senders[overflow_kind_e];

  // Buffers that may have overflowed since software last cleared the bit
  protected bit possible_kinds[overflow_kind_e];
  local realtime last_overdrafts[overflow_kind_e];

  // Senders that have exceeded their credits since the last reset
  local bit has_overdrawn[overflow_kind_e];

  // Overflow may have occurred in the clocks around the last clear
  protected bit clear_met_overdraft;
  local int unsigned clears;
  local int unsigned restarts;

  protected realtime last_link_error = -1s;
  protected realtime last_fatal = -1s;
  protected realtime last_nonfatal = -1s;

  covergroup overflows with function sample(overflow_kind_e kind,
                                            bit is_masked, bit is_fatal);
    option.per_instance = 1;
    option.comment = "ERG-01, buffers that overflowed and what software chose";
    kinds: coverpoint kind { ignore_bins none = {OverflowKindNone}; }
    masks: coverpoint is_masked;
    severities: coverpoint is_fatal;
    both: cross kinds, masks, severities;
  endgroup

  `uvm_component_utils(receiver_overflow_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    bus_imp = new("bus_imp", this);
    overflows = new();
  endfunction

  virtual function string rule_name(receiver_overflow_rule_e rule);
    return rule.name();
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      super.run_phase(phase);
      follow_overdrafts(OverflowKindFdiBuffer);
      follow_overdrafts(OverflowKindRdiBuffer);
      follow_later_requests(OverflowKindFdiBuffer);
      follow_later_requests(OverflowKindRdiBuffer);
      follow_losses(OverflowKindFdiBuffer);
      follow_losses(OverflowKindRdiBuffer);
    join
  endtask

  virtual function void restart();
    restarts++;
    has_overdrawn.delete();

    // Log of the first overflow is sticky
    if (!link.registers_survived) possible_kinds.delete();
  endfunction

  virtual function void note_rdi_change(logic [3:0] from, layer_event item);
    if (link.rdi == StatusLinkError) last_link_error = $realtime;
  endfunction

  virtual function void note_rdi_event(layer_event item);
    if (item.kind == LayerEventLinkErrorRaised) last_link_error = $realtime;
  endfunction

  virtual function void note_fdi_event(layer_event item);
    if (item.kind != LayerEventErrorReported) return;
    if (item.now.pl_trainerror && !item.past.pl_trainerror)
      last_fatal = $realtime;
    if (item.now.pl_nferror) last_nonfatal = $realtime;
  endfunction

  // Pins don't show whether the buffer still had room, so each of these
  // packets may be the lost one
  local task follow_overdrafts(overflow_kind_e kind);
    forever begin
      @(buses[kind].went_without_credit);
      has_overdrawn[kind] = 1;
      note_overdraft(kind);
    end
  endtask

  // Spec leaves open how many credits a sender has after it has exceeded
  // its limit. So each later request of this sender may overflow
  local task follow_later_requests(overflow_kind_e kind);
    layer_role_e sender = senders[kind];
    forever begin
      @(buses[kind].last_activity_time);
      if (has_overdrawn.exists(kind) &&
          buses[kind].last_packet_at[sender] == $realtime)
        note_overdraft(kind);
    end
  endtask

  local function void note_overdraft(overflow_kind_e kind);
    possible_kinds[kind] = 1;
    last_overdrafts[kind] = $realtime;
    hierarchy_checker.overflow_at = $realtime;
    status_checker.note_possible_overflow();
  endfunction

  local task follow_losses(overflow_kind_e kind);
    forever begin
      layer_config_checker bus = buses[kind];
      int unsigned old_clears, old_restarts;
      bit was_down;
      realtime since;
      @(bus.went_without_credit);
      was_down = link.rdi == StatusLinkError;
      since = $realtime - HEAD_START * cfg.clock_period;
      old_clears = clears;
      old_restarts = restarts;
      while ($realtime - bus.last_activity_time < SILENCE || has_excuse())
        #(cfg.clock_period);
      if (restarts != old_restarts || bus.unanswered[senders[kind]] == 0)
        continue;

      // "As RDI enters LinkError, they are dropped" is the contract for packets
      // of the remote, and the buffer wasn't full then
      if (was_down && kind == OverflowKindRdiBuffer) continue;
      if (clears == old_clears) status_checker.note_overflow();
      judge_loss(kind, since, was_down);
    end
  endtask

  // Buffer can't drain while the PHY accepts no packet from it
  local function bit has_excuse();
    return cfg.m_rdi_agent_cfg.withholds_wake || cfg.m_rdi_agent_cfg.withholds_credits;
  endfunction

  // An earlier overflow may have ended the link already
  local function void judge_loss(overflow_kind_e kind, realtime since,
                                 bit was_down);
    int unsigned index = RECEIVER_OVERFLOW;
    bit is_masked = model.uncorrectable_mask.get_mirrored_value() >> index;
    bit is_fatal = model.uncorrectable_severity.get_mirrored_value() >> index;
    note_verdict(is_masked);
    `AGENT_CHECK_RULE(ReceiverOverflowEndsLink, was_down || last_link_error >= since,
                ("expected the link to end for %s, actual %s", kind.name(),
                 status_name(link.rdi)))
    if (!value_checker.is_steady(model.uncorrectable_mask, since) ||
        !value_checker.is_steady(model.uncorrectable_severity, since)) return;
    overflows.sample(kind, is_masked, is_fatal);
    if (is_masked) return;
    `AGENT_CHECK_RULE(ReceiverOverflowSignaled,
                (is_fatal ? last_fatal : last_nonfatal) >= since,
                ("expected %s on FDI for %s, actual none",
                 is_fatal ? "pl_trainerror" : "pl_nferror", kind.name()))
  endfunction

  // For a planted fault that counts how often it could have been detected
  protected virtual function void note_verdict(bit is_masked);
  endfunction

  virtual function void write_bus(register_bus_item item);
    link_register register = model.find(item.address);
    if (register == null || item.is_denied !== 0) return;
    if (item.is_write && register == model.uncorrectable_status &&
        item.byte_enable[0] && item.data[RECEIVER_OVERFLOW]) begin
      clears++;
      forget_old_kinds(item.start_time - cfg.reaction_time());
    end

    // Field has no meaning while the status bit is clear
    if (item.is_write || register != model.header_log_2 ||
        possible_kinds.size() == 0 ||
        !status_checker.has_overflow(item.start_time)) return;
    `AGENT_CHECK_RULE(ReceiverOverflowKindNamed, names_possible_kind(item.data),
                ("expected one of %p, actual 0x%0h", possible_kinds, item.data))
  endfunction

  // Overflow that coincides with the clear is the first one after it
  local function void forget_old_kinds(realtime settled);
    foreach (last_overdrafts[kind])
      if (last_overdrafts[kind] < settled) possible_kinds.delete(kind);
    clear_met_overdraft = possible_kinds.size() != 0;
  endfunction

  // Field names the first overflow, and with two senders it is unknown
  // which one that is
  local function bit names_possible_kind(
      logic [link_register::WORD_BITS-1:0] header_log);
    foreach (possible_kinds[kind])
      if (header_log[OVERFLOW_KIND_LSB +: $bits(overflow_kind_e)] === kind)
        return 1;
    return 0;
  endfunction
endclass
