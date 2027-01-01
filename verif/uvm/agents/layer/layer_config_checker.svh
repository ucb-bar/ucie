// Checks the framing and the credits of both directions of the configuration
// bus
class layer_config_checker extends layer_checker;
  `uvm_component_utils(layer_config_checker)

  layer_link_status link;

  // Credits available to each sender
  local int credits[layer_role_e];
  realtime last_packet_at[layer_role_e];

  // Credits that may return for corrupted data that the receiver counted as a
  // packet
  local int unsigned allowed_credits[layer_role_e];

  // Requests of each side without a completion
  int unsigned unanswered[layer_role_e];
  realtime last_activity_time;
  event went_without_credit;

  // Spec has no time limit for the return of a credit. Credits are only
  // counted at the end of a run, after the bus has been idle for this time.
  localparam realtime SILENCE = 5us;

  // End of the time in which a test makes this agent withhold its own
  // credits
  local realtime withheld_until = -1s;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void restart();
    credits[LayerRoleUpper] = cfg.lower_config_credits;
    credits[LayerRoleLower] = cfg.upper_config_credits;
    unanswered[LayerRoleUpper] = 0;
    unanswered[LayerRoleLower] = 0;
    allowed_credits[LayerRoleUpper] = 0;
    allowed_credits[LayerRoleLower] = 0;
  endfunction

  function void allow_credit(layer_role_e sender);
    allowed_credits[sender]++;
  endfunction

  // Returned credit is available in the same clock, so credits come before
  // packets
  virtual function void check_clock(layer_pins_s past, layer_pins_s now);
    if (cfg.withholds_credits) withheld_until = $realtime;
    if (now.pl_cfg_crd) add_credit(LayerRoleUpper, cfg.lower_config_credits);
    if (now.lp_cfg_crd) add_credit(LayerRoleLower, cfg.upper_config_credits);
    if (credits[LayerRoleUpper] > 0) link.clocks_with_credit++;
  endfunction

  local function void add_credit(layer_role_e sender, int unsigned advertised);
    if (credits[sender] == advertised && allowed_credits[sender] != 0) begin
      allowed_credits[sender]--;
      return;
    end
    `AGENT_CHECK_RULE(LayerConfigCreditsWithinAdvertised, credits[sender] < advertised,
                ("expected at most %0d credits for the %s, actual one more",
                 advertised, sender.name()))
    if (credits[sender] < advertised) credits[sender]++;
  endfunction

  // Called for every clock between the first and the last phase of a packet
  function void check_phase_gap(layer_role_e sender, bit is_continued);
    `AGENT_CHECK_RULE(LayerConfigPhasesConsecutive, is_continued,
                ("%s expected all phases on consecutive clocks, actual a gap",
                 sender.name()))
  endfunction

  function void check_first_phase(layer_role_e sender, logic [4:0] opcode);
    layer_role_e receiver = sender == LayerRoleUpper ? LayerRoleLower : LayerRoleUpper;
    last_activity_time = $realtime;
    if (is_completion(opcode)) begin
      if (unanswered[receiver] != 0) unanswered[receiver]--;
      return;
    end
    if (is_register_request(opcode)) unanswered[sender]++;
    `AGENT_CHECK_RULE(LayerConfigCreditAvailable, credits[sender] > 0,
                ("%s expected a credit, actual none for opcode 0b%05b",
                 sender.name(), opcode))
    if (credits[sender] > 0) credits[sender]--;
    else -> went_without_credit;
    last_packet_at[sender] = $realtime;
  endfunction

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);

    // Injected fault can end the run while the test still withholds credits
    if ($realtime - withheld_until >= SILENCE)
      check_all_credits(LayerRoleUpper, cfg.lower_config_credits);
    check_all_credits(LayerRoleLower, cfg.upper_config_credits);
  endfunction

  local function void check_all_credits(layer_role_e sender,
                                        int unsigned advertised);
    if (!last_packet_at.exists(sender) ||
        $realtime - last_packet_at[sender] < SILENCE) return;
    `AGENT_CHECK_RULE(LayerConfigCreditsAllReturned, credits[sender] == advertised,
                ("expected all %0d credits of the %s back, actual %0d",
                 advertised, sender.name(), credits[sender]))
  endfunction
endclass
