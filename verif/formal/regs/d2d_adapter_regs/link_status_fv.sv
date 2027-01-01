// Link Status reports to software that the Link is up, its width and speed, and
// that one of these has changed.

module link_status_fv
  import spec_fdi_pkg::*;
  import spec_ltsm_pkg::*;
  import link_status_pkg::*;
#(
  parameter logic [14:0] STATUS_ADDRESS
) (
  input logic clk,
  input logic rst,

  // Software's reset of the Link, and the Controller reset that resets the PHY
  // too
  input logic link_rst,
  input logic controller_rst,

  // Register bus
  input logic a_valid,
  input logic a_ready,
  input logic [2:0] a_opcode,
  input logic [14:0] a_address,
  input logic [3:0] a_mask,
  input logic [31:0] a_data,
  input logic d_valid,
  input logic [31:0] d_data,

  // Accesses over the sideband, of the remote or of the Protocol Layer
  input logic sb_valid,
  input logic sb_ready,
  input logic sb_write,
  input logic sb_is_64,
  input logic [23:0] sb_address,
  input logic [7:0] sb_be,
  input logic [63:0] sb_data,

  // Link state as FDI, RDI and the PHY report it
  input logic [3:0] fdi_sts,
  input logic [3:0] rdi_sts,
  input logic [3:0] lt_state,
  input logic [2:0] width,
  input logic [3:0] speed,

  // Width of the first training
  input logic [2:0] first_width,

  // Software requested the current width
  input logic width_is_asked
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // TileLink opcode for a read
  localparam logic [2:0] GET = 3'd4;
  localparam int UP_BIT = 15, TRAINS_BIT = 16, CHANGED_BIT = 17,
      BW_CHANGED_BIT = 18;

  function automatic logic is_up(input logic [3:0] checked_state);
    return checked_state inside {STS_ACTIVE, STS_PMNAK, STS_L1, STS_L2,
        STS_RETRAIN};
  endfunction

  wire status_accessed = a_valid && a_ready &&
      a_address[14:2] == STATUS_ADDRESS[14:2];
  wire bus_reads = status_accessed && a_opcode == GET;
  wire bus_writes = status_accessed && a_opcode != GET;

  // It may also be the upper half of 64 bits
  wire sideband_low = sb_address == 24'(STATUS_ADDRESS) && !sb_is_64;
  wire sideband_high = sb_address == 24'(STATUS_ADDRESS - 15'h4) && sb_is_64;
  wire sideband_writes = sb_valid && sb_ready && sb_write && (sideband_low ||
      sideband_high);

  // Software clears an event with a 1. All of them are in one byte.
  wire [31:0] cleared_bits =
    (bus_writes && a_mask[2] ? a_data : '0) |
    (sideband_writes && (sideband_high ? sb_be[6] : sb_be[2]) ?
      (sideband_high ? sb_data[63:32] : sb_data[31:0]) : '0);

  // "This bit is a consolidated status of the RDI and FDI", and "If the Link is
  // actively retraining, this bit reflects a value of 1"
  wire link_up = is_up(fdi_sts) && is_up(rdi_sts);
  logic link_up_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) link_up_q <= 1'b0;
    else link_up_q <= link_up;
  end

  // "UCIe autonomously changed the Link width or speed to correct Link
  // reliability related issues". Only a change by a Retrain counts, from RDI
  // leaving Active until RDI returns or the Link is down.
  wire rdi_active = is_active(rdi_sts);

  // Width and speed of the last cycle in Active. FDI may enter Active a cycle
  // after RDI, which can be the cycle in which RDI leaves Active.
  logic rdi_active_q, active_since_up, retrain_running;
  logic [2:0] active_width, width_q, first_width_q;
  logic [3:0] active_speed, speed_q;
  logic width_requested_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {rdi_active_q, active_since_up, retrain_running, width_requested_q} <= '0;
      {active_width, active_speed} <= '0;
      {width_q, first_width_q, speed_q} <= '0;
    end else begin
      {width_q, first_width_q, speed_q} <= {width, first_width, speed};
      width_requested_q <= width_is_asked;
      if (rdi_active) {active_width, active_speed} <= {width, speed};
      rdi_active_q <= rdi_active;
      active_since_up <= link_up && (rdi_active || rdi_active_q ||
          active_since_up);
      retrain_running <= link_up && !rdi_active && (rdi_active_q ||
          active_since_up);
    end
  end

  // Link that is down keeps its last width and speed
  wire retrain_recovers = retrain_running && link_up && rdi_active;
  wire retrain_drops_link = retrain_running && !link_up;
  wire [2:0] new_width = link_up ? width : width_q;
  wire [3:0] new_speed = link_up ? speed : speed_q;

  // New speed is always a hardware choice, as a Retrain only takes "the
  // next-lower data rate". So is a new width, except one that software
  // requested on either die, as Apply Lane Repair "will trigger a width
  // degrade". The width of the first training corrects no fault.
  wire width_change_requested = link_up ? width_is_asked : width_requested_q;
  wire speed_changes = new_speed != active_speed;
  wire width_changes = new_width != active_width &&
                     new_width != (link_up ? first_width : first_width_q);
  wire bw_changes = speed_changes || width_changes && !width_change_requested;

  // Each cause separately, then the cycles in which the bit may be set at all.
  // The limit of two cycles after the Retrain is a choice of the design, not of
  // the spec.
  localparam int CAUSE_SPEED = 0, CAUSE_WIDTH = 1, CAUSE_LINK_DOWN = 2,
      CAUSE_COUNT = 6;

  // Only a reset of the Controller takes a Retrain to Reset
  localparam logic [3:0][3:0] DOWN_STATES =
    {STS_RESET, STS_LINKERROR, STS_DISABLED, STS_LINKRESET};
  logic [CAUSE_COUNT-1:0] causes, causes_q, bw_changed_causes;
  assign causes[CAUSE_SPEED] = retrain_recovers && speed_changes;
  assign causes[CAUSE_WIDTH] = retrain_recovers && width_changes &&
      !width_change_requested;
  for (genvar i = 0; i < $size(DOWN_STATES); i++) begin : g_end
    assign causes[CAUSE_LINK_DOWN + i] = retrain_drops_link && bw_changes &&
      (fdi_sts == DOWN_STATES[i] || rdi_sts == DOWN_STATES[i]);
  end
  wire bw_may_change = (retrain_recovers || retrain_drops_link) && bw_changes;
  wire unreported_degrade = (retrain_recovers ||
      retrain_drops_link) && !bw_changes && width_changes;

  // Reset of the Controller also takes the Link down, and 0 means "No Link
  // status change since the last time SW cleared this bit". The spec defines no
  // software reset of these registers. The design holds the events cleared
  // during its own software reset.
  logic changed, bw_may_change_q, bw_allowed, degrade_seen;
  always_ff @(posedge clk) begin
    if (rst || link_rst) begin
      {changed, causes_q, bw_changed_causes, degrade_seen} <= '0;
      {bw_may_change_q, bw_allowed} <= rst ?
          '0 : {bw_may_change, bw_may_change_q || bw_may_change};
    end else begin
      changed <= link_up != link_up_q || changed && !cleared_bits[CHANGED_BIT];
      causes_q <= causes;

      // Software may have read the bit one cycle earlier
      bw_changed_causes <= cleared_bits[BW_CHANGED_BIT] ?
          '0 : bw_changed_causes | causes_q;
      bw_may_change_q <= bw_may_change;
      bw_allowed <= bw_may_change || bw_may_change_q ||
          bw_allowed && !cleared_bits[BW_CHANGED_BIT];
      degrade_seen <= unreported_degrade ||
          degrade_seen && !cleared_bits[BW_CHANGED_BIT];
    end
  end

  ////////////////
  // Assertions //
  ////////////////
  assert_link_status_up_bit_matches_rdi_and_fdi: assert property (
      bus_reads |-> d_valid && d_data[UP_BIT] == link_up
  );

  assert_link_status_reports_width: assert property (
      bus_reads && link_up |-> d_data[10:7] == width
  );

  assert_link_status_reports_speed: assert property (
      bus_reads && link_up |-> d_data[14:11] == speed
  );

  assert_link_status_training_bit_set: assert property (
      bus_reads && link_trains(lt_state, rdi_sts, fdi_sts) |->
          d_data[TRAINS_BIT]
  );

  // Retraining "completes (as indicated by bit 16)", so it isn't over while
  // RDI or FDI is in Retrain, also after a PHY failure. The Adapter counts as
  // well, "or the Adapter LSM has not moved to Active yet" (pl_phyinrecenter of
  // FDI, which may drive this bit).
  wire in_retrain = STS_RETRAIN inside {rdi_sts, fdi_sts};

  assert_link_status_training_bit_set_in_retrain: assert property (
      bus_reads && in_retrain |-> d_data[TRAINS_BIT]
  );

  assert_link_status_training_bit_clear: assert property (
      bus_reads && !link_trains(lt_state, rdi_sts, fdi_sts) |->
          !d_data[TRAINS_BIT]
  );

  // The one cycle of delay is a choice of the design
  assert_link_status_changed_bit_matches_model: assert property (
      bus_reads |-> d_data[CHANGED_BIT] == changed
  );

  // Also if software's target is that speed
  assert_link_status_bandwidth_bit_on_speed_change: assert property (
      bus_reads && bw_changed_causes[CAUSE_SPEED] |-> d_data[BW_CHANGED_BIT]
  );

  assert_link_status_bandwidth_bit_on_width_change: assert property (
      bus_reads && bw_changed_causes[CAUSE_WIDTH] |-> d_data[BW_CHANGED_BIT]
  );

  // Retrain that ends as the Link goes down counts as well
  for (genvar i = 0; i < $size(DOWN_STATES); i++) begin : g_ends
    assert_link_status_bandwidth_bit_on_retrain_to_down: assert property (
        bus_reads && bw_changed_causes[CAUSE_LINK_DOWN + i] |->
            d_data[BW_CHANGED_BIT]
    );
  end

  assert_link_status_no_bandwidth_bit_on_requested_width: assert property (
      bus_reads && !bw_allowed && degrade_seen |-> !d_data[BW_CHANGED_BIT]
  );

  // No report at a first training, at the training after the Link was down, or
  // a second time
  assert_link_status_no_bandwidth_bit_without_cause: assert property (
      bus_reads && !bw_allowed && !degrade_seen |-> !d_data[BW_CHANGED_BIT]
  );

  ////////////
  // Covers //
  ////////////
  cover_link_status_speed_degrade_reported: cover property (
      retrain_recovers && speed < active_speed && width == active_width ##[1:3]
        bus_reads && d_data[BW_CHANGED_BIT]
  );

  cover_link_status_width_degrade_reported: cover property (
      retrain_recovers && causes[CAUSE_WIDTH] && width < active_width &&
          speed == active_speed
        ##[1:3] bus_reads && d_data[BW_CHANGED_BIT]
  );

  // Hardware reduces the width again after software has reduced it
  cover_link_status_width_narrowed_after_request: cover property (
      retrain_running && width_is_asked
          ##1 (retrain_running && !rdi_active) [*0:3] ##1
        causes[CAUSE_WIDTH] ##[1:3] bus_reads && d_data[BW_CHANGED_BIT]
  );
  for (genvar i = 0; i < $size(DOWN_STATES); i++) begin : g_ended
    cover_link_status_retrain_to_down_reported: cover property (
        !bw_allowed && causes[CAUSE_LINK_DOWN + i] ##[1:3]
          bus_reads && !d_data[UP_BIT] && d_data[BW_CHANGED_BIT]
    );
  end

  // FDI is down in the clock in which RDI returns
  cover_link_status_rdi_back_as_fdi_down: cover property (
      causes[CAUSE_LINK_DOWN] && rdi_sts == STS_ACTIVE
          ##[1:3] bus_reads && d_data[BW_CHANGED_BIT]
  );

  cover_link_status_phy_fails_in_retrain: cover property (
      bus_reads && rdi_sts == STS_RETRAIN && lt_state == LT_TRAINERROR &&
        d_data[UP_BIT]
  );

  cover_link_status_adapter_retrain_only: cover property (
      bus_reads && fdi_sts == STS_RETRAIN && is_active(rdi_sts) &&
        lt_state == LT_ACTIVE && d_data[UP_BIT]
  );

  // Changes that are not reported, which are a width that software requested,
  // the width of the first training, and a new Link
  wire no_bandwidth_read = bus_reads && !d_data[BW_CHANGED_BIT];

  cover_link_status_requested_width_not_reported: cover property (
      retrain_recovers && unreported_degrade ##3 no_bandwidth_read
  );

  cover_link_status_first_width_not_reported: cover property (
      retrain_recovers && width == first_width && width != active_width
          ##3 no_bandwidth_read
  );

  cover_link_status_new_link_not_reported: cover property (
      $rose(rdi_active) && !link_up && width < active_width &&
          speed < active_speed ##1
        rdi_active [*1:3] ##1 link_up && rdi_active ##[1:3] no_bandwidth_read
  );

  // Each event is cleared alone, over the bus and over the sideband
  for (genvar i = CHANGED_BIT; i <= BW_CHANGED_BIT; i++) begin : g_clears
    cover_link_status_each_event_cleared_alone: cover property (
        d_data[BW_CHANGED_BIT:CHANGED_BIT] == '1 && bus_reads
            ##1 bus_writes && cleared_bits[i] ##1
          bus_reads &&
              d_data[BW_CHANGED_BIT:CHANGED_BIT] == 2'(i == CHANGED_BIT ? 2 : 1)
    );
  end

  cover_link_status_cleared_over_sideband: cover property (
      bw_changed_causes != '0 && sideband_writes && cleared_bits[BW_CHANGED_BIT]
          ##[1:4]
        bus_reads && !d_data[BW_CHANGED_BIT]
  );

  // Link is still up as the Controller is reset, with no change to report
  cover_link_status_changed_by_controller_reset: cover property (
      link_up && link_up_q && !changed ##1 controller_rst ##[1:3]
        bus_reads && !d_data[UP_BIT] && d_data[CHANGED_BIT]
  );

  // Next change arrives while software clears the previous one
  cover_link_status_changes_again_during_clear: cover property (
      bus_writes && cleared_bits[CHANGED_BIT] && changed && link_up != link_up_q
          ##1
        bus_reads && d_data[CHANGED_BIT]
  );

endmodule

bind D2DAdapterRegsView link_status_fv #(
  .STATUS_ADDRESS(15'(verif_cfg_pkg::LINK_CAPABILITY_BASE + 'h8))
) u_link_status (
  .clk, .rst(dom_rst), .link_rst(ctrl_linkReset), .controller_rst,
  .a_valid(bus_a_valid), .a_ready(bus_a_ready), .a_opcode(bus_a_bits_opcode),
  .a_address(bus_a_bits_address), .a_mask(bus_a_bits_mask),
  .a_data(bus_a_bits_data), .d_valid(bus_d_valid), .d_data(bus_d_bits_data),
  .sb_valid(dut.io_regs_sidebandRegTarget_req_valid),
  .sb_ready(dut.io_regs_sidebandRegTarget_req_ready),
  .sb_write(dut.io_regs_sidebandRegTarget_req_bits_write),
  .sb_is_64(dut.io_regs_sidebandRegTarget_req_bits_is64),
  .sb_address(dut.io_regs_sidebandRegTarget_req_bits_logicalOffset),
  .sb_be(dut.io_regs_sidebandRegTarget_req_bits_be),
  .sb_data(dut.io_regs_sidebandRegTarget_req_bits_wdata),
  .fdi_sts(proto_status_linkState), .rdi_sts(rdi_plStateSts),
  .lt_state(phy_status_ltState), .width(phy_status_linkWidth),
  .speed(phy_status_freqSel), .first_width(phy_status_initLinkWidth),
  .width_is_asked(phy_status_widthIsAsked));
