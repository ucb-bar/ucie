// Coverage of how the links of one die came up, what ended them and what
// followed. All values are read from the wires, and the bins are the cases that
// the spec allows for a x16 or x8 module of a Standard Package, even if this
// design can't reach them.
class link_life_coverage extends uvm_component;
  // Bits of the two error status registers that the spec defines
  localparam int UNCORRECTABLE_BITS = 6;
  localparam int CORRECTABLE_BITS   = 5;

  typedef enum int {
    LinkDownCauseRetrain, LinkDownCauseLinkReset, LinkDownCauseDisabled, LinkDownCauseLinkError,
    LinkDownCauseTrainError, LinkDownCauseControllerReset
  } link_down_cause_e;

  // Second cause can occur before the link is up again
  typedef enum int {
    LinkOutcomeUpAsBefore, LinkOutcomeUpSlower, LinkOutcomeUpNarrower, LinkOutcomeCutShort,
    LinkOutcomeStayedDown
  } link_outcome_e;
  localparam string ACTIVE = "LinkMgmt.RDI.Rsp.Active";
  localparam string WAY    = "PHYRETRAIN.retrain start resp";

  uvm_analysis_imp_packet_out #(sb_packet, link_life_coverage)
    packet_out_export;
  uvm_analysis_imp_packet_in #(sb_packet, link_life_coverage)
    packet_in_export;

  ucie_env_cfg cfg;
  train_log    log;

  // Link of this die's transmitter
  virtual link_if link_vif;

  local bit answered;
  local bit got_answer;
  local bit was_up;
  local int old_gts;
  local int old_lanes;

  // Set until another link is up, with the cause that ended the last link
  local bit               pending;
  local link_down_cause_e cause;
  local bit               by_us;
  local ltsm_state_e      ended_in;

  covergroup up_cg with function sample(
    int gts, lanes_t lanes, bit crossed, clk_mode_e clock, int postamble
  );
    rate_cp: coverpoint gts {bins gts [] = {4, 8, 12, 16, 24, 32};}
    lanes_cp: coverpoint lanes {
      bins all       = {16'hffff};
      bins lower_8   = {16'h00ff};
      bins upper_8   = {16'hff00};
      bins lanes_0_3 = {16'h000f};
      bins lanes_4_7 = {16'h00f0};
    }
    crossed_cp: coverpoint crossed;
    clock_cp: coverpoint clock;
    postamble_cp: coverpoint postamble iff (clock == ClkModeGated) {
      bins least    = {16};
      bins one_word = {32};
      bins short    = {[33:96]};
      bins long     = {[97:$]};
    }
    rate_x_lanes: cross rate_cp, lanes_cp;
    rate_x_clock: cross rate_cp, clock_cp;
    rate_x_postamble: cross rate_cp, postamble_cp;
    lanes_x_crossed: cross lanes_cp, crossed_cp;
    lanes_x_clock: cross lanes_cp, clock_cp;
  endgroup

  covergroup end_cg with function sample(
    link_down_cause_e cause, bit by_us, ltsm_state_e state, link_outcome_e outcome
  );
    cause_cp: coverpoint cause;
    side_cp: coverpoint by_us {bins us = {1}; bins the_remote = {0};}
    state_cp: coverpoint state {bins state [] = {[LtsmStateReset:LtsmStateTrainError]};}
    outcome_cp: coverpoint outcome;

    // No signal on the wires shows a reset, so its side and state aren't known
    cause_x_side: cross cause_cp, side_cp {
      ignore_bins unknown = binsof(cause_cp) intersect {LinkDownCauseControllerReset};
    }

    // Retrain is only requested from Active. A die can be in Active while the
    // other one is still in LINKINIT or already in PHYRETRAIN
    cause_x_state: cross cause_cp, state_cp {
      ignore_bins unknown  = binsof(cause_cp) intersect {LinkDownCauseControllerReset};
      ignore_bins training = binsof(cause_cp) intersect {LinkDownCauseRetrain} &&
        binsof(state_cp) intersect {[LtsmStateReset:LtsmStateRepair], LtsmStateTrainError};
    }

    // Reset is only recognized once the next link is up. A retrain that fails
    // ends in TRAINERROR, which is then the cause.
    cause_x_outcome: cross cause_cp, outcome_cp {
      ignore_bins unknown = binsof(cause_cp) intersect {LinkDownCauseControllerReset} &&
        binsof(outcome_cp) intersect {LinkOutcomeCutShort, LinkOutcomeStayedDown};
      ignore_bins failed  = binsof(cause_cp) intersect {LinkDownCauseRetrain} &&
        binsof(outcome_cp) intersect {LinkOutcomeStayedDown};
    }
  endgroup

  // State in which a retrain continues, as agreed by the dies
  covergroup way_cg with function sample(logic [2:0] way);
    way_cp: coverpoint way {
      bins txselfcal = {3'b001};
      bins speedidle = {3'b010};
      bins repair    = {3'b100};
    }
  endgroup

  covergroup error_cg with function sample(bit correctable, int index);
    uncorrectable_cp: coverpoint index iff (!correctable) {
      bins status [] = {[0:UNCORRECTABLE_BITS-1]};
    }
    correctable_cp: coverpoint index iff (correctable) {
      bins status [] = {[0:CORRECTABLE_BITS-1]};
    }
  endgroup

  `uvm_component_utils(link_life_coverage)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    packet_out_export = new("packet_out_export", this);
    packet_in_export  = new("packet_in_export", this);
    up_cg             = new();
    end_cg            = new();
    way_cg            = new();
    error_cg          = new();
  endfunction

  function void write_packet_out(sb_packet packet);
    if (!packet.is_message()) return;
    follow_end(packet, 1);
    if (packet.msg_name() == WAY) way_cg.sample(packet.msginfo());
    if (packet.msg_name() == ACTIVE) begin
      answered = 1;
      if (got_answer) come_up();
    end
  endfunction

  function void write_packet_in(sb_packet packet);
    if (!packet.is_message()) return;
    follow_end(packet, 0);
    if (packet.msg_name() == ACTIVE) begin
      got_answer = 1;
      if (answered) come_up();
    end
  endfunction

  // Both dies request most of these, and only the first request counts
  local function void follow_end(sb_packet packet, bit sent);
    link_down_cause_e next;
    if (!ends_link(packet.msg_name(), next)) return;
    if (pending && cause == next) return;

    // PHY goes down through TRAINERROR, which isn't a new cause
    if (pending && next == LinkDownCauseTrainError &&
        cause inside {LinkDownCauseLinkReset, LinkDownCauseDisabled, LinkDownCauseLinkError})
            return;
    if (pending) end_cg.sample(cause, by_us, ended_in, LinkOutcomeCutShort);
    pending    = 1;
    cause      = next;
    by_us      = sent;
    ended_in   = log.state();
    answered   = 0;
    got_answer = 0;
  endfunction

  local static function bit ends_link(string message, output link_down_cause_e cause);
    case (message)
      "LinkMgmt.RDI.Req.Retrain":   cause = LinkDownCauseRetrain;
      "LinkMgmt.RDI.Req.LinkReset": cause = LinkDownCauseLinkReset;
      "LinkMgmt.RDI.Req.Disable":   cause = LinkDownCauseDisabled;
      "LinkMgmt.RDI.Req.LinkError": cause = LinkDownCauseLinkError;
      "TRAINERROR Entry req":       cause = LinkDownCauseTrainError;
      default: return 0;
    endcase
    return 1;
  endfunction

  local function void come_up();
    int     gts       = cfg.nearest_rate(1000.0 / (link_vif.last_ui / 1ps));
    lanes_t lanes     = log.tx_lanes();
    int     postamble = cfg.postamble_words[log.die_index] * UI_PER_WORD;
    if (postamble < link_vif.least_postamble_ui())
      postamble = link_vif.least_postamble_ui();
    up_cg.sample(gts, lanes, link_vif.crossed, cfg.clock_of(log.die_index),
                 postamble);

    // Without a message, only a reset of the controller ends a link
    if (was_up && !pending) begin
      cause    = LinkDownCauseControllerReset;
      by_us    = 1;
      ended_in = LtsmStateActive;
      pending  = 1;
    end
    if (pending && was_up) end_cg.sample(cause, by_us, ended_in,
                                         compare(gts, $countones(lanes)));
    pending    = 0;
    was_up     = 1;
    old_gts    = gts;
    old_lanes  = $countones(lanes);
    answered   = 0;
    got_answer = 0;
  endfunction

  local function link_outcome_e compare(int gts, int lanes);
    if (gts < old_gts) return LinkOutcomeUpSlower;
    if (lanes < old_lanes) return LinkOutcomeUpNarrower;
    return LinkOutcomeUpAsBefore;
  endfunction

  // For a test in which the link stayed down because no die started it. The end
  // of every run brings it up again.
  function void stays_down();
    if (pending) end_cg.sample(cause, by_us, ended_in, LinkOutcomeStayedDown);
  endfunction

  function void report_phase(uvm_phase phase);
    stays_down();
    for (int i = 0; i < UNCORRECTABLE_BITS; i++)
      if (log.uncorrectable[i]) error_cg.sample(0, i);
    for (int i = 0; i < CORRECTABLE_BITS; i++)
      if (log.correctable[i]) error_cg.sample(1, i);
  endfunction
endclass
