// Link information that the Adapter drives to the Protocol Layer on FDI. Only
// the Adapter is responsible for it, so it is asserted when the Adapter is the
// DUT.

module fdi_link_info_props
  import spec_fdi_pkg::*;
#(
  parameter bit PROTOCOL_IS_DUT = 1'b1,
  parameter bit ONE_CLOCK = 1'b1,
  parameter bit HAS_FLITS = 1'b0
) (
  input logic clk,
  input logic rst,
  input logic [3:0] pl_state_sts,
  input logic pl_inband_pres,
  input logic pl_protocol_vld,
  input logic [3:0] pl_protocol,
  input logic [3:0] pl_protocol_flitfmt,
  input logic pl_cerror,
  input logic pl_nferror,
  input logic pl_trainerror,
  input logic pl_phyinl1,
  input logic pl_phyinl2,
  input logic pl_phyinrecenter,
  input logic [2:0] pl_speedmode,
  input logic pl_max_speedmode,
  input logic [2:0] pl_lnk_cfg
);

  default clocking cb @(posedge clk); endclocking

  // Reset may arrive at any time and changes every signal, so the rules skip
  // the cycle after it, which the reset rule checks
  logic rst_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) rst_q <= 1'b1;
    else rst_q <= 1'b0;
  end

  // Just out of reset, which may end before the clock has ticked. With
  // free-running clocks nothing is known before the first edge, so only the end
  // of a reset is checked there.
  wire from_rst = rst_q && !rst || ONE_CLOCK && $past(rst);
  default disable iff (rst || rst_q);

  wire link_up = is_active(pl_state_sts) || pl_state_sts == STS_RETRAIN;

  property p_outputs_low_in_reset;
    from_rst |-> !pl_inband_pres && !pl_protocol_vld && !pl_cerror &&
      !pl_nferror && !pl_trainerror && !pl_phyinl1 && !pl_phyinl2 &&
      !pl_phyinrecenter && !pl_max_speedmode && pl_protocol == '0 &&
      pl_protocol_flitfmt == '0 && pl_speedmode == '0 && pl_lnk_cfg == '0;
  endproperty

  // pl_inband_pres is held during the bring-up and while the Link is up
  property p_inband_pres_held_while_link_up; link_up |->
      pl_inband_pres; endproperty

  // Value from before a down state is ignored in the next bring-up
  logic inband_pres_is_stale;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      inband_pres_is_stale <= 1'b0;
    end else begin
      inband_pres_is_stale <= pl_inband_pres &&
        (inband_pres_is_stale || drops_data(pl_state_sts));
    end
  end
  property p_inband_pres_new_for_each_link; link_up |->
      !inband_pres_is_stale; endproperty

  // Both values are stable once the Protocol Layer may sample them, which it
  // may do before the Link is up
  wire protocol_sampled = pl_state_sts == STS_RESET && pl_inband_pres &&
    pl_protocol_vld;
  property p_protocol_stable_while_sampled;
    $past(protocol_sampled) && protocol_sampled |->
      $stable({pl_protocol, pl_protocol_flitfmt});
  endproperty
  property p_protocol_valid_before_active;
    $past(pl_state_sts) == STS_RESET && is_active(pl_state_sts) |->
      $past(protocol_sampled);
  endproperty
  property p_protocol_valid_falls_only_when_down;
    $fell(pl_protocol_vld) |-> pl_state_sts inside {STS_LINKERROR, STS_RESET};
  endproperty

  // Both sides advertise only Streaming, in Raw Format and the formats that are
  // built, so the Protocol Layer never samples anything else
  property p_sampled_protocol_is_streaming_raw;
    protocol_sampled |-> pl_protocol == PROTOCOL_STREAMING &&
      (pl_protocol_flitfmt == FORMAT_RAW ||
       HAS_FLITS && is_flit_format(pl_protocol_flitfmt));
  endproperty

  // Stays set until the state has gone from LinkError to Reset
  logic trainerror_required_q;
  wire linkerror_exit = $past(pl_state_sts) == STS_LINKERROR &&
    pl_state_sts == STS_RESET;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      trainerror_required_q <= 1'b0;
    end else begin
      trainerror_required_q <= (trainerror_required_q ||
          $rose(pl_trainerror)) && !linkerror_exit;
    end
  end
  property p_trainerror_held_through_linkerror;
    trainerror_required_q && !linkerror_exit |-> pl_trainerror;
  endproperty

  if (PROTOCOL_IS_DUT) begin : g_protocol
    assume_fdi_link_info_outputs_low_in_reset: assume property (
        disable iff (1'b0) p_outputs_low_in_reset
    );

    assume_fdi_link_info_inband_pres_held_while_link_up: assume property (
        p_inband_pres_held_while_link_up
    );

    assume_fdi_link_info_inband_pres_new_for_each_link: assume property (
        p_inband_pres_new_for_each_link
    );

    assume_fdi_link_info_protocol_stable_while_sampled: assume property (
        p_protocol_stable_while_sampled
    );

    assume_fdi_link_info_protocol_valid_before_active: assume property (
        p_protocol_valid_before_active
    );

    assume_fdi_link_info_protocol_valid_falls_only_when_down: assume property (
        p_protocol_valid_falls_only_when_down
    );

    assume_fdi_link_info_trainerror_held_through_linkerror: assume property (
        p_trainerror_held_through_linkerror
    );

    assume_fdi_link_info_sampled_protocol_is_streaming_raw: assume property (
        p_sampled_protocol_is_streaming_raw
    );
    // Rules below are not assumed, as the Protocol Layer only forwards
    // those values
  end else begin : g_adapter
    assert_fdi_link_info_outputs_low_in_reset: assert property (
        disable iff (1'b0) p_outputs_low_in_reset
    );

    assert_fdi_link_info_inband_pres_held_while_link_up: assert property (
        p_inband_pres_held_while_link_up
    );

    assert_fdi_link_info_inband_pres_new_for_each_link: assert property (
        p_inband_pres_new_for_each_link
    );

    assert_fdi_link_info_protocol_stable_while_sampled: assert property (
        p_protocol_stable_while_sampled
    );

    assert_fdi_link_info_protocol_valid_before_active: assert property (
        p_protocol_valid_before_active
    );

    assert_fdi_link_info_protocol_valid_falls_only_when_down: assert property (
        p_protocol_valid_falls_only_when_down
    );

    assert_fdi_link_info_trainerror_held_through_linkerror: assert property (
        p_trainerror_held_through_linkerror
    );

    assert_fdi_link_info_sampled_protocol_is_streaming_raw: assert property (
        p_sampled_protocol_is_streaming_raw
    );

    // Checked more broadly than when sampled, as the pins are always meaningful
    assert_fdi_link_info_protocol_is_streaming: assert property (
        pl_protocol_vld |-> pl_protocol == PROTOCOL_STREAMING
    );

    assert_fdi_link_info_format_is_raw: assert property (
        pl_protocol_vld |-> pl_protocol_flitfmt == FORMAT_RAW
    );

    assert_fdi_link_info_no_phy_power_state: assert property (
        !pl_phyinl1 && !pl_phyinl2
    );
    // Speed and width belong to the Physical Layer and are compared with RDI's
  end

  cover_fdi_link_info_inband_pres_rises_again: cover property (
      $rose(pl_inband_pres) ##[1:$] $fell(pl_inband_pres) ##[1:$]
        $rose(pl_inband_pres)
  );

  cover_fdi_link_info_trainerror_until_linkerror_exit: cover property (
      trainerror_required_q && linkerror_exit
  );

endmodule
