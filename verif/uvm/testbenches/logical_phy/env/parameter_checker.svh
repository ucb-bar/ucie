// The design offers the capabilities in its registers, and responds to the
// remote's offer with the common settings. Management and priority packets
// require the feature extensions of the sideband, which the design doesn't
// have. It must never offer them or agree to them
class parameter_checker extends uvm_subscriber #(sideband_packet);
  phy_parameters_s local_side;

  int unsigned messages_checked;
  int unsigned offers_checked;

  localparam int unsigned EXTENSIONS_BIT = 14;
  localparam int unsigned FIRST_RESERVED_BIT = 16;

  local phy_parameters_s offered;

  `uvm_component_utils(parameter_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void write(sideband_packet t);
    if (t.message == SidebandMsgMbInitParamConfigurationReq &&
        t.direction == SidebandDirectionFromRemote) offered = t.data;
    if (t.direction != SidebandDirectionToRemote) return;
    judge_offer(t);
    case (t.message)
      SidebandMsgMbInitParamConfigurationReq:
        compare_with("parameters_as_configured", local_side, t.data);
      SidebandMsgMbInitParamConfigurationResp:
        compare_with("parameters_agreed", agreed(t.data), t.data);
      default: ;
    endcase
  endfunction

  // From the bits on the wires, including the reserved ones, which have no
  // current definition
  local function void judge_offer(sideband_packet t);
    bit [63:0] bits = t.data_seen;
    bit has_offer;
    case (t.message)
      SidebandMsgMbInitParamConfigurationReq, SidebandMsgMbInitParamConfigurationResp:
        has_offer = bits[EXTENSIONS_BIT] || bits[63:FIRST_RESERVED_BIT] != 0;
      SidebandMsgMbInitParamSbfeReq, SidebandMsgMbInitParamSbfeResp:
        has_offer = bits != 0;
      default: return;
    endcase
    judging_log::note(get_name());
    offers_checked++;
    if (has_offer)
      `uvm_error("no_extensions_offered", $sformatf(
          "expected no extension and no reserved bit, actual %s with %016h",
          t.message.name(), bits))
  endfunction

  // Clock phase is fixed only where it matters or where no side requested
  // it
  local function phy_parameters_s agreed(phy_parameters_s answer);
    phy_parameters_s wanted = '0;
    wanted.maximum_rate = local_side.maximum_rate < offered.maximum_rate ?
                          local_side.maximum_rate : offered.maximum_rate;
    wanted.requests_running_clock = offered.requests_running_clock;
    wanted.requests_quarter_rate = offered.requests_quarter_rate;
    if (!(wanted.maximum_rate inside {DataRate24Gt, DataRate32Gt}))
      wanted.requests_quarter_rate &= answer.requests_quarter_rate;
    wanted.has_sideband_extensions = local_side.has_sideband_extensions &&
                                     offered.has_sideband_extensions;
    wanted.adjusts_at_runtime = local_side.adjusts_at_runtime &&
                                offered.adjusts_at_runtime;
    return wanted;
  endfunction

  local function void compare_with(string rule_id, phy_parameters_s wanted,
                                   phy_parameters_s seen);
    judging_log::note(get_name());
    messages_checked++;
    if (seen != wanted)
      `uvm_error(rule_id, $sformatf("expected %p, actual %p", wanted, seen))
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("parameters_summary", $sformatf("%0d checked, %0d of them for offers",
        messages_checked, offers_checked), UVM_LOW)
  endfunction
endclass
