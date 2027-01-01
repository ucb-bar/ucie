typedef enum int {
  FdiBringUpPresenceHeldWhileLinkUp,
  FdiBringUpPresenceFallsBetweenLinks,
  FdiBringUpPresenceLowWhileLinkDown,
  FdiBringUpProtocolValidHeldWhileLinkUp,
  FdiBringUpProtocolIsStreamingRaw,
  FdiBringUpProtocolValidBeforeActive,
  FdiBringUpTrainingShownUntilActive
} fdi_bring_up_rule_e;

// Checks pl_inband_pres and the protocol pins while the link comes up and goes
// down
class fdi_bring_up_checker extends layer_pin_checker #(fdi_bring_up_rule_e);
  `uvm_component_utils(fdi_bring_up_checker)

  // pl_inband_pres has not been low since the last time the link was up
  local bit presence_held_since_link_up;
  local bit was_down;
  local bit protocol_may_end;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function string rule_name(fdi_bring_up_rule_e rule);
    return rule.name();
  endfunction

  virtual function void restart();
    presence_held_since_link_up = 0;
    was_down = 0;
    protocol_may_end = 0;
  endfunction

  virtual function void check_clock(layer_pins_s past, layer_pins_s now);
    note_link(past, now);
    check_presence(past, now);
    check_protocol(past, now);
    if (past.pl_state_sts == now.pl_state_sts &&
        (now.pl_state_sts == StatusRetrain ||
         now.pl_state_sts == StatusReset && past.pl_inband_pres &&
         now.pl_inband_pres))
      `AGENT_CHECK_RULE(FdiBringUpTrainingShownUntilActive, now.pl_phyinrecenter,
                  ("expected pl_phyinrecenter 1 until Active, actual 0 in %s",
                   status_name(now.pl_state_sts)))
  endfunction

  local function void note_link(layer_pins_s past, layer_pins_s now);
    if (is_link_down(now.pl_state_sts) && now.pl_state_sts != StatusReset)
    begin
      presence_held_since_link_up = now.pl_inband_pres;
      was_down = 1;
    end else if (!now.pl_inband_pres) presence_held_since_link_up = 0;
  endfunction

  // pl_inband_pres may only fall while the link goes down
  local function void check_presence(layer_pins_s past, layer_pins_s now);
    if (is_link_down(now.pl_state_sts) && now.pl_state_sts != StatusReset)
      `AGENT_CHECK_RULE(FdiBringUpPresenceLowWhileLinkDown, !now.pl_inband_pres,
                  ("expected pl_inband_pres 0 in %s, actual 1",
                   status_name(now.pl_state_sts)))
    if (past.pl_inband_pres && !now.pl_inband_pres)
      `AGENT_CHECK_RULE(FdiBringUpPresenceHeldWhileLinkUp, was_down &&
                        is_link_down(now.pl_state_sts),
                  ("expected pl_inband_pres 1 while the link is up, %s",
                   {"actual 0 in ", status_name(now.pl_state_sts)}))
    if (past.pl_state_sts != StatusReset ||
        now.pl_state_sts != StatusActive) return;
    if (was_down)
      `AGENT_CHECK_RULE(FdiBringUpPresenceFallsBetweenLinks, !presence_held_since_link_up,
                  ("expected pl_inband_pres 0 while down, actual 1 throughout"))
    was_down = 0;
  endfunction

  local function void check_protocol(layer_pins_s past, layer_pins_s now);
    bit is_ending = past.pl_state_sts != now.pl_state_sts &&
                    now.pl_state_sts inside {StatusReset, StatusLinkError};
    if (is_ending) protocol_may_end = 1;
    if (past.pl_protocol_vld && !now.pl_protocol_vld)
      `AGENT_CHECK_RULE(FdiBringUpProtocolValidHeldWhileLinkUp, protocol_may_end,
                  ("expected 1 until Reset or LinkError, actual 0 in %s",
                   status_name(now.pl_state_sts)))

    // If both change in the same clock, the order can't be observed
    if (!past.pl_protocol_vld && now.pl_protocol_vld)
      protocol_may_end = is_ending;
    if (now.pl_state_sts == StatusReset && now.pl_inband_pres &&
        now.pl_protocol_vld)
      `AGENT_CHECK_RULE(FdiBringUpProtocolIsStreamingRaw, now.pl_protocol == PROTOCOL_STREAMING &&
                  now.pl_protocol_flitfmt == FORMAT_RAW,
                  ("expected Streaming in Raw Format, actual 0b%04b 0b%04b",
                   now.pl_protocol, now.pl_protocol_flitfmt))

    // Protocol Layer samples pl_protocol only in Reset
    if (past.pl_state_sts == StatusReset && now.pl_state_sts == StatusActive)
      `AGENT_CHECK_RULE(FdiBringUpProtocolValidBeforeActive,
                  past.pl_inband_pres && past.pl_protocol_vld,
                  ("expected the protocol shown in Reset, actual 0b%0b 0b%0b",
                   past.pl_inband_pres, past.pl_protocol_vld))
  endfunction
endclass
