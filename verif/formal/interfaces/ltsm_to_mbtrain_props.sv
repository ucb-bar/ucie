// Guarantees of the LTSM to MBTrainSM. link_training_sm asserts them and
// mbtrain assumes them. `rst` is the substate reset, held through RESET.
// in_mbtrain is high while the LTSM is in MBTRAIN, the only state that routes
// the sideband and test engines to the module.

module ltsm_to_mbtrain_props #(
  parameter bit LTSM_IS_DUT = 1'b1
) (
  input logic clk,
  input logic rst,
  input logic in_mbtrain,
  input logic start,

  // Training continues. Once the LTSM abandons it, on a timeout, an error or a
  // TRAINERROR handshake, it accepts no width from the module.
  input logic live,
  input logic done,
  input logic [3:0] state,
  input logic goto_valid,
  input logic [1:0] goto,
  input logic phy_in_retrain,
  input logic clear_retrain,
  input logic pause,
  input logic pause_resume,
  input logic [2:0] local_lanes,
  input logic [2:0] remote_lanes,
  input logic tx_width_valid,
  input logic [2:0] new_local_map,
  input logic rx_width_valid,
  input logic [2:0] new_remote_map,
  input logic [3:0] max_rate,
  input logic x8_negotiated,

  // Software degrade target, which follows Runtime Link Test Control
  // and the current width
  input logic degrade_target_valid,
  input logic [2:0] sw_degrade,
  input logic sideband_rx_valid,
  input logic sideband_tx_ready
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam logic [1:0] GOTO_REPAIR = 2'd2;
  localparam logic [3:0] TO_PHYRETRAIN = 4'd13, TO_LINKINIT = 4'd14;

  // Set once MBTRAIN has started, once the module has handed over to PHYRETRAIN
  // or LINKINIT, and once its resume message has arrived
  logic start_seen, handover_seen, resume_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      start_seen <= 1'b0;
      handover_seen <= 1'b0;
      resume_seen <= 1'b0;
    end else begin
      if (start) start_seen <= 1'b1;
      if (in_mbtrain && state inside {TO_PHYRETRAIN, TO_LINKINIT}) begin
        handover_seen <= 1'b1;
      end else if (goto_valid) handover_seen <= 1'b0;
      if (pause_resume) resume_seen <= 1'b1;
    end
  end

  // Started only in MBTRAIN and stopped on done. A timeout may stop it at any
  // time. It starts again only on a return from PHYRETRAIN.
  property p_start_only_in_mbtrain;
    (start |-> in_mbtrain) and (done |-> !start) and
    ($rose(start) |-> !start_seen || $past(goto_valid));
  endproperty

  // After a handover, PHYRETRAIN sends the module back to a defined substate,
  // which is the only way back into MBTRAIN once it has run
  property p_goto_only_after_handover;
    (goto_valid |-> !in_mbtrain && handover_seen && goto != 2'd3) and
    (goto_valid |=> in_mbtrain) and
    ($rose(in_mbtrain) && start_seen |-> $past(goto_valid));
  endproperty

  // PHY_IN_RETRAIN is set outside MBTRAIN and cleared only by the module or by
  // RESET, which may last one cycle. The module reads it only in MBTRAIN, where
  // a clear takes effect in the next cycle.
  property p_retrain_flag_changes;
    ($rose(phy_in_retrain) |-> !in_mbtrain) and
    ($fell(phy_in_retrain) |-> $past(clear_retrain || rst)) and
    (in_mbtrain && clear_retrain |=> !phy_in_retrain);
  endproperty

  // After MBTRAIN has run, the widths change only when the module writes them
  // in MBTRAIN, or back to the full Target Link Width on a return to REPAIR
  property p_local_lanes_only_change_as_written;
    ($past(in_mbtrain && tx_width_valid && live) |->
       local_lanes == $past(new_local_map)) and
    (start_seen && !$past(in_mbtrain && tx_width_valid && live) &&
     !$past(goto_valid && goto == GOTO_REPAIR) |-> $stable(local_lanes));
  endproperty
  property p_remote_lanes_only_change_as_written;
    ($past(in_mbtrain && rx_width_valid && live) |->
       remote_lanes == $past(new_remote_map)) and
    (start_seen && !$past(in_mbtrain && rx_width_valid && live) &&
     !$past(goto_valid && goto == GOTO_REPAIR) |-> $stable(remote_lanes));
  endproperty
  property p_full_width_restored_for_repair;
    $past(goto_valid && goto == GOTO_REPAIR) |->
      local_lanes == remote_lanes &&
      (x8_negotiated ? local_lanes == 3'b011 : local_lanes inside {3'b011,
          3'b001});
  endproperty

  // Settings that MBINIT negotiated are stable once MBTRAIN has run
  property p_negotiated_settings_stable;
    start_seen |-> $stable({max_rate, x8_negotiated});
  endproperty

  // At most 32 GT/s
  property p_max_rate_within_scope;
    max_rate <= 4'd5;
  endproperty

  // Lane maps that MBINIT leaves are widths of the package, and so is the
  // software target
  function automatic logic is_package_lane_map(logic [2:0] lane_map_code);
    return x8_negotiated ? lane_map_code inside {3'b011, 3'b100, 3'b101}
               : lane_map_code inside {3'b001, 3'b010, 3'b011};
  endfunction
  property p_lane_maps_defined_at_entry;
    in_mbtrain && !start_seen |->
        is_package_lane_map(local_lanes) && is_package_lane_map(remote_lanes);
  endproperty

  // Both Lane maps give the same width when MBTRAIN first starts, as MBINIT
  // leaves them (mbinit assert_mbinit_to_ltsm_equal_widths_at_done)
  function automatic logic [4:0] lane_count(logic [2:0] lane_map_code);
    case (lane_map_code)
      3'b011: return x8_negotiated ? 5'd8 : 5'd16;
      3'b001, 3'b010: return 5'd8;
      3'b100, 3'b101: return 5'd4;
      default: return 5'd0;
    endcase
  endfunction
  property p_equal_widths_at_entry;
    in_mbtrain && !start_seen |->
        lane_count(local_lanes) == lane_count(remote_lanes);
  endproperty

  // Software repair target is one half of the full local width
  property p_software_degrade_target_defined;
    in_mbtrain && degrade_target_valid |->
        is_package_lane_map(sw_degrade) && sw_degrade != 3'b011 &&
      local_lanes == 3'b011 && (!x8_negotiated ||
          sw_degrade inside {3'b100, 3'b101});
  endproperty

  // Only MBTRAIN routes the sideband to the module
  property p_sideband_only_in_mbtrain;
    sideband_rx_valid || sideband_tx_ready |-> in_mbtrain;
  endproperty

  // Once the remote's resume message has arrived the pause is not requested
  // again until reset
  property p_no_pause_after_resume;
    resume_seen |-> !pause;
  endproperty

  if (LTSM_IS_DUT) begin : g_ltsm
    assert_ltsm_to_mbtrain_start_only_in_mbtrain: assert property (
        p_start_only_in_mbtrain
    );

    assert_ltsm_to_mbtrain_goto_only_after_handover: assert property (
        p_goto_only_after_handover
    );

    assert_ltsm_to_mbtrain_retrain_flag_changes: assert property (
        p_retrain_flag_changes
    );

    assert_ltsm_to_mbtrain_local_lanes_only_change_as_written: assert property (
        p_local_lanes_only_change_as_written
    );

    assert_ltsm_to_mbtrain_remote_lanes_only_change_as_written: assert property
        (
            p_remote_lanes_only_change_as_written
        );

    assert_ltsm_to_mbtrain_full_width_restored_for_repair: assert property (
        p_full_width_restored_for_repair
    );

    assert_ltsm_to_mbtrain_negotiated_settings_stable: assert property (
        p_negotiated_settings_stable
    );

    assert_ltsm_to_mbtrain_sideband_only_in_mbtrain: assert property (
        p_sideband_only_in_mbtrain
    );

    assert_ltsm_to_mbtrain_no_pause_after_resume: assert property (
        p_no_pause_after_resume
    );

    assert_ltsm_to_mbtrain_max_rate_within_scope: assert property (
        p_max_rate_within_scope
    );

    assert_ltsm_to_mbtrain_lane_maps_defined_at_entry: assert property (
        p_lane_maps_defined_at_entry
    );

    assert_ltsm_to_mbtrain_equal_widths_at_entry: assert property (
        p_equal_widths_at_entry
    );

    assert_ltsm_to_mbtrain_software_degrade_target_defined: assert property (
        p_software_degrade_target_defined
    );
  end else begin : g_mbtrain
    assume_ltsm_to_mbtrain_start_only_in_mbtrain: assume property (
        p_start_only_in_mbtrain
    );

    assume_ltsm_to_mbtrain_goto_only_after_handover: assume property (
        p_goto_only_after_handover
    );

    assume_ltsm_to_mbtrain_retrain_flag_changes: assume property (
        p_retrain_flag_changes
    );

    assume_ltsm_to_mbtrain_local_lanes_only_change_as_written: assume property (
        p_local_lanes_only_change_as_written
    );

    assume_ltsm_to_mbtrain_remote_lanes_only_change_as_written: assume property
        (
            p_remote_lanes_only_change_as_written
        );

    assume_ltsm_to_mbtrain_full_width_restored_for_repair: assume property (
        p_full_width_restored_for_repair
    );

    assume_ltsm_to_mbtrain_negotiated_settings_stable: assume property (
        p_negotiated_settings_stable
    );

    assume_ltsm_to_mbtrain_sideband_only_in_mbtrain: assume property (
        p_sideband_only_in_mbtrain
    );

    assume_ltsm_to_mbtrain_no_pause_after_resume: assume property (
        p_no_pause_after_resume
    );

    assume_ltsm_to_mbtrain_max_rate_within_scope: assume property (
        p_max_rate_within_scope
    );

    assume_ltsm_to_mbtrain_lane_maps_defined_at_entry: assume property (
        p_lane_maps_defined_at_entry
    );

    assume_ltsm_to_mbtrain_equal_widths_at_entry: assume property (
        p_equal_widths_at_entry
    );

    assume_ltsm_to_mbtrain_software_degrade_target_defined: assume property (
        p_software_degrade_target_defined
    );
  end

endmodule
