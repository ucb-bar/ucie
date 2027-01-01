typedef enum int {
  LinkSpeedMaximumSpeedPassedOn,
  LinkSpeedPassedOn,
  LinkSpeedWidthPassedOn
} link_speed_rule_e;

// FDI has to show the speed and width of the PHY. Each is checked as FDI enters
// Active, where the Protocol Layer may read it
class link_speed_checker extends adapter_checker #(link_speed_rule_e);
  // Values as RDI entered Active. The maximum speed only counts for an entry
  // from Reset
  local link_speed_s trained;

  `uvm_component_utils(link_speed_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function string rule_name(link_speed_rule_e rule);
    return rule.name();
  endfunction

  virtual function void note_rdi_change(logic [3:0] from, layer_event item);
    link_speed_s speed = speed_of(item.now);
    if (link.rdi != StatusActive || is_active(from)) return;
    trained.mode = speed.mode;
    trained.width = speed.width;
    if (from == StatusReset) trained.maximum = speed.maximum;
  endfunction

  virtual function void note_fdi_change(logic [3:0] from, layer_event item);
    link_speed_s speed = speed_of(item.now);
    if (link.fdi != StatusActive || is_active(from)) return;

    // Without RDI in Active there is no value to compare. Another rule reports
    // that case
    if (!was_lately(link.rdi_active)) return;
    if (from == StatusReset)
      `AGENT_CHECK_RULE(LinkSpeedMaximumSpeedPassedOn, speed.maximum === trained.maximum,
                  ("expected pl_max_speedmode 0b%0b as on RDI, actual 0b%0b",
                   trained.maximum, speed.maximum))
    `AGENT_CHECK_RULE(LinkSpeedPassedOn, speed.mode === trained.mode,
                ("expected pl_speedmode 0b%0b as on RDI, actual 0b%0b",
                 trained.mode, speed.mode))
    `AGENT_CHECK_RULE(LinkSpeedWidthPassedOn, speed.width === trained.width,
                ("expected pl_lnk_cfg 0b%0b as on RDI, actual 0b%0b",
                 trained.width, speed.width))
  endfunction
endclass
