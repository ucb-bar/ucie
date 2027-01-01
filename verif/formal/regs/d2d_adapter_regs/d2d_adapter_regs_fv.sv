// Guarantees of the register block to the Physical Layer, with software
// free to write any register at any time. Link training assumes them.

module d2d_adapter_regs_fv
  import verif_cfg_pkg::*;
  import spec_fdi_pkg::*;
  import spec_ltsm_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic chip_rst,
  input logic dom_rst,
  input logic controller_rst,
  input logic [3:0] phy_status_ltState,
  input logic [3:0] proto_status_linkState,
  input logic [3:0] rdi_plStateSts,
  input logic proto_ctrl_requestRetrain,
  input logic proto_ctrl_requestLinkReset,
  input logic proto_ctrl_requestDisable,
  input logic proto_ctrl_requestLinkError,
  input logic phy_ctrl_swStartLinkTraining,
  input logic phy_ctrl_linkTrainingParameters_comparisonMode,
  input logic [2:0] phy_ctrl_targetWidthCode,
  input logic phy_ctrl_localPhyParamSettings_valid,
  input logic [3:0] phy_ctrl_localPhyParamSettings_bits_maxDataRate,
  input logic phy_ctrl_localPhyParamSettings_bits_sbFeatExt,
  input logic [2:0] phy_status_linkWidth,
  input logic [3:0] phy_status_freqSel,
  input logic phy_status_widthIsAsked,
  input logic phy_status_remoteLinkErrorRequest,
  input logic phy_ctrl_remoteLinkErrorLogged,
  input logic phy_ctrl_trainerCtrl_job_valid,
  input logic [1:0] phy_ctrl_trainerCtrl_job_bits_clockPhase
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (dom_rst);

  // Data rate codes, 4 GT/s is 0. Above 32 GT/s is out of scope.
  localparam logic [3:0] RATE_32G = 4'd5;

  // Logical Lane Map codes of a x16 module
  localparam logic [2:0] LOWER_8 = 3'b001;
  localparam logic [2:0] ALL_16 = 3'b011;

  wire [3:0] rate = phy_ctrl_localPhyParamSettings_bits_maxDataRate;
  wire start = phy_ctrl_swStartLinkTraining;
  wire [3:0] st = phy_status_ltState;

  function automatic logic is_up(input logic [3:0] rdi_state);
    return rdi_state inside {STS_ACTIVE, STS_PMNAK, STS_L1, STS_L2,
        STS_RETRAIN};
  endfunction

  ///////////
  // Reset //
  ///////////
  // The registers reset synchronously, so the control clock must run before
  // their reset is released. The chip releases the reset through a synchronizer
  // of this clock.
  logic clock_edge_seen, clock_in_reset_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) clock_edge_seen <= 1'b0;
    else clock_edge_seen <= 1'b1;
  end
  always_ff @(posedge clk or negedge dom_rst) begin
    if (!dom_rst) clock_in_reset_seen <= 1'b0;
    else clock_in_reset_seen <= 1'b1;
  end

  assume_adapter_regs_chip_reset_at_start: assume property (
      disable iff (rst) !clock_edge_seen |-> chip_rst
  );

  assume_adapter_regs_clock_before_reset_release: assume property (
      @(negedge dom_rst) disable iff (rst) clock_in_reset_seen
  );

  // Software reset of the controller alone comes from a register of this
  // clock. The PHY and the Protocol Layer reset with it and without delay, so
  // they are down in the same cycle (controller_reset) and in the first cycle
  // after it.
  logic controller_was_rst;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) controller_was_rst <= 1'b1;
    else controller_was_rst <= controller_rst;
  end
  wire controller_in_reset = controller_rst || controller_was_rst;

  assume_adapter_regs_layers_in_reset: assume property (
      controller_in_reset |-> phy_status_ltState == LT_RESET &&
        rdi_plStateSts == STS_RESET && proto_status_linkState == STS_RESET
  );

  // RDI and FDI follow the same state diagram and neither enters L1 or L2.
  // rdi_controller proves RDI's (assert_rdi_state_allowed_transitions,
  // assert_rdi_state_no_power_state) and d2d_adapter FDI's
  // (assert_rdi_state_allowed_transitions in fdi_state_props,
  // assert_fdi_state_no_power_state).
  wire link_rst = dom_rst || controller_in_reset;
  rdi_status_props #(.RDI_IS_DUT(1'b0), .HAS_POWER_STATES(1'b0)) u_rdi_sts (
    .clk, .rst(link_rst), .rdi_state(rdi_plStateSts));
  rdi_status_props #(.RDI_IS_DUT(1'b0), .HAS_POWER_STATES(1'b0)) u_fdi_sts (
    .clk, .rst(link_rst), .rdi_state(proto_status_linkState));

  // FDI follows RDI into Active (assert_d2d_adapter_active_over_rdi_active)
  assume_adapter_regs_fdi_active_after_rdi: assume property (
      proto_status_linkState == STS_ACTIVE &&
      $past(proto_status_linkState) inside {STS_RESET, STS_RETRAIN} |->
        is_active($past(rdi_plStateSts))
  );

  // FDI is down before RDI comes up with a new Link, by d2d_adapter's
  // assert_d2d_adapter_down_before_new_link and
  // assert_d2d_adapter_no_request_while_up.
  assume_adapter_regs_fdi_down_before_new_link: assume property (
      is_active(rdi_plStateSts) && $past(rdi_plStateSts) == STS_RESET |->
        !is_up(proto_status_linkState)
  );

  // FDI goes down no further than RDI. It leaves LinkReset and Disabled only
  // after RDI was there (assert_adapter_state_linkreset_done,
  // assert_adapter_state_disabled_done), and RDI enters LinkError first
  // (assert_adapter_state_linkerror_after_rdi).
  logic rdi_down_seen;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) begin
      rdi_down_seen <= 1'b1;
    end else begin
      rdi_down_seen <= !is_up(rdi_plStateSts) ||
        rdi_down_seen && !is_up(proto_status_linkState);
    end
  end

  assume_adapter_regs_fdi_reset_follows_rdi: assume property (
      proto_status_linkState == STS_RESET &&
      $past(proto_status_linkState) != STS_RESET && !controller_in_reset |->
        rdi_down_seen
  );

  // Requested width comes from a Retrain
  // (assert_link_training_width_source_reported) and holds until the next
  // REPAIR ends (assert_link_training_width_source_held,
  // assert_link_training_settled_lane_codes_stable). No training starts with
  // one (assert_link_training_full_width_at_training_start). REPAIR may clear
  // the flag and keep the width.
  assume_adapter_regs_width_request_rises_in_retrain: assume property (
      $rose(phy_status_widthIsAsked) |->
        $past(phy_status_ltState) inside {LT_PHYRETRAIN, LT_MBTRAIN}
  );

  assume_adapter_regs_no_width_request_in_sbinit: assume property (
      phy_status_ltState == LT_SBINIT |-> !phy_status_widthIsAsked
  );

  assume_adapter_regs_width_request_stable_in_linkup: assume property (
      $past(phy_status_ltState) inside {LT_LINKINIT, LT_ACTIVE} &&
      !controller_in_reset |-> $stable(phy_status_widthIsAsked)
  );

  // PHY trains only outside Active, so width and speed are stable while RDI
  // is Active (assert_link_training_rate_width_held_while_rdi_active in
  // link_training_sm)
  assume_adapter_regs_width_and_speed_stable_in_active: assume property (
      is_active(rdi_plStateSts) && is_active($past(rdi_plStateSts)) &&
      !controller_in_reset |->
        $stable(phy_status_linkWidth) && $stable(phy_status_freqSel)
  );

  cover_adapter_regs_controller_reset_after_retrain: cover property (
      proto_ctrl_requestRetrain ##1 controller_rst ##1 !controller_rst
  );

  ////////////////
  // Assertions //
  ////////////////
  // There are always settings to advertise
  assert_adapter_regs_settings_valid: assert property (
      phy_ctrl_localPhyParamSettings_valid
  );

  assert_adapter_regs_rate_in_scope: assert property (rate <= RATE_32G);

  // Management Transport is not supported
  assert_adapter_regs_no_sideband_feature_extension: assert property (
      !phy_ctrl_localPhyParamSettings_bits_sbFeatExt
  );

  // RDI's exit from LinkError reads the log of the remote's request, so the log
  // is set from the next cycle on, even if software clears it then
  assert_adapter_regs_remote_link_error_logged: assert property (
      phy_status_remoteLinkErrorRequest |=> phy_ctrl_remoteLinkErrorLogged
  );

  cover_adapter_regs_link_error_log_cleared: cover property (
      phy_ctrl_remoteLinkErrorLogged ##1 !phy_ctrl_remoteLinkErrorLogged
  );

  // Software cannot choose the comparison mode. The states that act on single
  // Lanes need per-Lane results.
  assert_adapter_regs_compares_by_lane: assert property (
      !phy_ctrl_linkTrainingParameters_comparisonMode
  );

  // Trainer supports three clock phases, whatever software writes
  assert_adapter_regs_job_clock_phase_legal: assert property (
      phy_ctrl_trainerCtrl_job_valid |->
        phy_ctrl_trainerCtrl_job_bits_clockPhase != 2'd3
  );

  // Target Link Width has x16 and x8 for this module
  assert_adapter_regs_target_width_legal: assert property (
      phy_ctrl_targetWidthCode inside {ALL_16, LOWER_8}
  );

  // Link is up while FDI and RDI both are, Retrain included. A Start
  // written while a down Link trains is ignored. An earlier Start is held back
  // by software's down-state requests and may appear once they end.
  wire link_up = is_up(proto_status_linkState) && is_up(rdi_plStateSts);
  wire link_is_training = st inside {LT_SBINIT, LT_MBINIT, LT_MBTRAIN,
      LT_LINKINIT,
                           LT_PHYRETRAIN};
  wire down_state_requested = proto_ctrl_requestLinkReset ||
      proto_ctrl_requestDisable ||
               proto_ctrl_requestLinkError;

  assert_adapter_regs_start_ignored_while_link_trains: assert property (
      link_is_training && !link_up && !start && !down_state_requested |=> !start
  );

  cover_adapter_regs_start_during_retrain: cover property (
      link_is_training && link_up && !start && !down_state_requested ##1 start
  );

  // Start of the current training must clear when the training reaches
  // ACTIVE, otherwise the Link would train again immediately. That Start was
  // set when the training began, or appeared while a down Link was training. A
  // Start written on an up Link remains for the full training that it requests.
  wire rose = start && !$past(start);
  logic start_in_training, rdi_down_since_sbinit;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) begin
      start_in_training <= 1'b0;
    end else begin
      start_in_training <= start && !controller_in_reset &&
        (start_in_training ||
            st == LT_SBINIT && $past(st) != LT_SBINIT && $past(start) ||
         rose && link_is_training && !is_up(rdi_plStateSts));
    end
  end

  assert_adapter_regs_start_cleared_in_active: assert property (
      st != LT_ACTIVE ##1 st == LT_ACTIVE && start && start_in_training |=>
          !start
  );

  // PHY starts in RESET, trains in order
  // (assert_link_training_only_legal_state_arcs) and never enters L1 or L2
  // (assert_link_training_never_l1_l2)
  logic [3:0] ltsm_state_q;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) ltsm_state_q <= LT_RESET;
    else if (controller_rst) ltsm_state_q <= LT_RESET;
    else ltsm_state_q <= st;
  end

  assume_adapter_regs_ltsm_arc_legal: assume property (
      st != LT_L1_L2 &&
        (st == ltsm_state_q || lt_arc(ltsm_state_q, st) || controller_in_reset)
  );

  // RDI is down until the Link trains
  // (assert_link_training_rdi_down_until_trained) and Active before the PHY is
  // (assert_link_training_active_only_from_linkinit). After RDI goes down, the
  // PHY reaches ACTIVE again only through RESET
  // (assert_link_training_up_link_lost_needs_reset).
  assume_adapter_regs_rdi_down_before_training: assume property (
      st inside {LT_RESET, LT_SBINIT, LT_MBINIT} |-> !is_up(rdi_plStateSts)
  );
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) rdi_down_since_sbinit <= 1'b0;
    else if (st == LT_SBINIT) rdi_down_since_sbinit <= 1'b0;
    else if ($past(is_up(rdi_plStateSts)) && !is_up(rdi_plStateSts)) begin
      rdi_down_since_sbinit <= 1'b1;
    end
  end

  assume_adapter_regs_rdi_active_before_phy: assume property (
      st == LT_ACTIVE && ltsm_state_q == LT_LINKINIT |->
        $past(rdi_plStateSts) == STS_ACTIVE
  );

  assume_adapter_regs_link_down_restarts_from_reset: assume property (
      st == LT_ACTIVE && ltsm_state_q != LT_ACTIVE |-> !rdi_down_since_sbinit
  );

  // Retrain applies to the current Link only. It is cleared by the time the
  // Link is down, and a write on a down Link has no effect.
  assert_adapter_regs_retrain_cleared_on_link_down: assert property (
      st inside {LT_RESET, LT_SBINIT, LT_MBINIT} &&
          !$rose(controller_in_reset) |->
        !proto_ctrl_requestRetrain
  );

  cover_adapter_regs_retrain_lost_in_train_error: cover property (
      proto_ctrl_requestRetrain && st == LT_ACTIVE ##1 st == LT_TRAINERROR
  );

  ////////////
  // Covers //
  ////////////
  // Software can select both widths and every rate up to 32 GT/s
  cover_adapter_regs_target_x8: cover property (
      phy_ctrl_targetWidthCode == LOWER_8
  );

  cover_adapter_regs_target_x16_again: cover property (
      phy_ctrl_targetWidthCode == LOWER_8 ##1
        phy_ctrl_targetWidthCode == ALL_16
  );
  for (genvar r = 0; r <= RATE_32G; r++) begin : g_rate
    cover_adapter_regs_each_rate: cover property (rate == 4'(r));
  end

  cover_adapter_regs_start_cleared_by_training: cover property (
      st != LT_ACTIVE ##1 st == LT_ACTIVE && start && start_in_training
          ##1 !start
  );

  cover_adapter_regs_start_kept_by_new_request: cover property (
      st != LT_ACTIVE ##1 st == LT_ACTIVE && start && !start_in_training
          ##1 start
  );

endmodule

bind D2DAdapterRegsView d2d_adapter_regs_fv u_fv (.*);
