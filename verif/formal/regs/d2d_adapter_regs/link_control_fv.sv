// Start and Retrain of Link Control. Each stays set from software's write until
// the training that it requested, or that was running at the write, has ended
// "with either success or error".

module link_control_fv
  import spec_fdi_pkg::*;
  import spec_ltsm_pkg::*;
#(
  parameter logic [14:0] CONTROL_ADDRESS
) (
  input logic clk,
  input logic rst,

  // Resets of the Link and of the Controller by software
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
  input logic sb_resp_valid,
  input logic sb_resp_ready,
  input logic [63:0] sb_resp_data,
  input logic sb_resp_unsupported,

  // Link state as FDI, RDI and the PHY report it
  input logic [3:0] fdi_sts,
  input logic [3:0] rdi_sts,
  input logic [3:0] st,

  // Training error, which takes the PHY to TRAINERROR
  input logic training_fails,

  // Requested down state delays Start
  input logic asks_down,
  input logic start,
  input logic retrain
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam int START_BIT = 10, RETRAIN_BIT = 11;

  function automatic logic is_up(input logic [3:0] checked_state);
    return checked_state inside {STS_ACTIVE, STS_PMNAK, STS_L1, STS_L2,
        STS_RETRAIN};
  endfunction
  wire link_up = is_up(fdi_sts) && is_up(rdi_sts);

  logic in_reset_q;
  always_ff @(posedge clk or posedge controller_rst) begin
    if (controller_rst) in_reset_q <= 1'b1;
    else in_reset_q <= rst || link_rst;
  end
  wire in_reset = controller_rst || link_rst || in_reset_q;

  logic [3:0] ltsm_state_q, ltsm_state_qq;
  always_ff @(posedge clk) begin
    if (rst || controller_rst) begin
      {ltsm_state_q, ltsm_state_qq} <= {LT_RESET, LT_RESET};
    end else begin
      {ltsm_state_q, ltsm_state_qq} <= {st, ltsm_state_q};
    end
  end
  wire active_settled = st == LT_ACTIVE && ltsm_state_q == LT_ACTIVE &&
      ltsm_state_qq == LT_ACTIVE;

  // Start reads as undefined while it is delayed by a down state
  logic [31:0] care, value, bits, to;
  always_comb begin
    {care, value} = '0;
    care[START_BIT] = !asks_down || start;
    value[START_BIT] = start;
    care[RETRAIN_BIT] = 1'b1;
    value[RETRAIN_BIT] = retrain;
  end
  register_word_fv u_word (.at(CONTROL_ADDRESS), .paired(1'b1),
    .clk, .rst, .a_valid, .a_ready, .a_opcode, .a_address, .a_mask, .a_data,
    .d_valid, .d_data, .sb_valid, .sb_ready, .sb_write, .sb_is_64,
    .sb_address, .sb_be, .sb_data, .sb_resp_valid, .sb_resp_ready,
    .sb_resp_data, .sb_resp_unsupported, .care, .value, .bits, .to);
  wire start_written = bits[START_BIT] && to[START_BIT];
  wire retrain_written = bits[RETRAIN_BIT] && to[RETRAIN_BIT];

  ///////////
  // Start //
  ///////////
  // "When set to 1, Link training starts", on a Link that is up or in RESET
  assert_link_control_start_taken: assert property (
      start_written && !in_reset && (link_up && active_settled ||
          st == LT_RESET &&
        ltsm_state_q == LT_RESET && !link_up) |=> start || asks_down || in_reset
  );

  // "If the Link is up when this bit is set to 1 from 0, the Link will go
  // through full training", also during a retraining. A 1 written over a 1
  // isn't "from 0" and requests nothing new.
  assert_link_control_start_taken_on_link_up: assert property (
      start_written && !start && link_up && !in_reset |=>
        start || asks_down || in_reset
  );

  // Only a write "in between RESET and ACTIVE states" is ignored, and
  // TRAINERROR is outside them. In its first cycle the failed training is still
  // ending.
  assert_link_control_start_taken_in_train_error: assert property (
      start_written && st == LT_TRAINERROR && ltsm_state_q == LT_TRAINERROR &&
          !in_reset
        |=> start || asks_down || in_reset
  );

  // Start belongs to this training if the training began with it, or if
  // software wrote it while the Link was down and already training. Such a
  // write "is ignored" and must not request another training. The state at the
  // time of the write counts, and the pin reflects Start one cycle later. A
  // Start that appears once a down request ends is delayed, not new.
  logic start_in_training, start_or_down_pending_q, rdi_up_q;
  always_ff @(posedge clk) begin
    start_or_down_pending_q <= !rst && (start || asks_down);
    rdi_up_q <= !rst && is_up(rdi_sts);
  end
  wire start_ignored = start && !start_or_down_pending_q && !rdi_up_q &&
    ltsm_state_q inside {LT_SBINIT, LT_MBINIT, LT_MBTRAIN, LT_LINKINIT};
  always_ff @(posedge clk) begin
    if (rst || in_reset) begin
      start_in_training <= 1'b0;
    end else begin
      start_in_training <= start &&
        (start_in_training || start_ignored ||
            st == LT_SBINIT && ltsm_state_q == LT_RESET);
    end
  end

  // Training error ends Start. d2d_adapter_regs_fv checks the successful end.
  assert_link_control_start_cleared_by_train_error: assert property (
      start_in_training && start && st == LT_TRAINERROR &&
          ltsm_state_q != LT_TRAINERROR &&
        !start_written && !in_reset |=> !start
  );

  // Start stays set until a training begins, even across the end of a
  // retraining, so that the request is not lost
  logic no_training_since_start;
  always_ff @(posedge clk) begin
    if (rst || controller_rst) begin
      no_training_since_start <= 1'b0;
    end else begin
      no_training_since_start <= st != LT_SBINIT &&
        (!start && !asks_down || no_training_since_start);
    end
  end

  assert_link_control_start_held_until_training: assert property (
      start && no_training_since_start && st != LT_SBINIT && !bits[START_BIT] &&
          !in_reset |=>
        start || asks_down || in_reset
  );

  cover_link_control_start_kept_through_retrain: cover property (
      start && no_training_since_start && !in_reset && st == LT_PHYRETRAIN ##1
        st == LT_TRAINERROR ##1 start
  );

  cover_link_control_start_cleared_by_train_error: cover property (
      start_in_training && start && st == LT_TRAINERROR ##1 !start && !in_reset
  );

  // New Start during the cleanup of the failed training
  cover_link_control_start_written_in_train_error: cover property (
      start_in_training && start && st == LT_TRAINERROR &&
          ltsm_state_q != LT_TRAINERROR ##1
        start_written && st == LT_TRAINERROR ##1 start
  );

  // 1 written over a set Start ends with the current training, and a later 1
  // written over 0 starts a new one
  cover_link_control_start_written_over_start: cover property (
      start_written && start && link_up && !in_reset ##1 !start && !asks_down &&
        !in_reset && !training_fails && st == LT_ACTIVE
  );

  cover_link_control_start_taken_again: cover property (
      start_written && start && link_up && !in_reset ##1 !start && !asks_down &&
        !in_reset ##[1:$] start_written && !start && link_up && !in_reset
            ##1 start
  );

  cover_link_control_start_retrains_link: cover property (
      start_written && link_up && active_settled
          ##[1:$] st == LT_RESET && start && !in_reset
  );

  /////////////
  // Retrain //
  /////////////
  // Retrain reads 1 from the next cycle if the Link is up. The first two cycles
  // in ACTIVE are excluded, as software cannot yet observe that the previous
  // training has ended, so its end may clear the new request.
  assert_link_control_retrain_taken_on_link_up: assert property (
      retrain_written && link_up && active_settled && !training_fails &&
          !in_reset |=>
        retrain || in_reset
  );

  assert_link_control_retrain_held_while_link_up: assert property (
      retrain && link_up && active_settled && !training_fails && !in_reset |=>
        retrain || in_reset || bits[RETRAIN_BIT] || !link_up ||
            $past(bits[RETRAIN_BIT])
  );

  // "If the Link is down when this bit is set, there is no effect"
  assert_link_control_retrain_ignored_on_link_down: assert property (
      !retrain && !is_up(fdi_sts) && !is_up(rdi_sts) |=> !retrain
  );

  // Retrain clears when the training ends. A successful retraining ends with
  // the PHY back in ACTIVE from PHYRETRAIN and RDI up, and clears the request
  // that was set in PHYRETRAIN. A later write may request the next one.
  // d2d_adapter_regs_fv checks a reset of the Controller.
  logic retrain_in_this_training;
  always_ff @(posedge clk) begin
    if (rst || in_reset) begin
      retrain_in_this_training <= 1'b0;
    end else begin
      retrain_in_this_training <= retrain && !retrain_written &&
        (retrain_in_this_training || st == LT_PHYRETRAIN);
    end
  end

  assert_link_control_retrain_cleared_by_success: assert property (
      retrain_in_this_training && is_active(rdi_sts) && st == LT_ACTIVE &&
          !retrain_written &&
        !in_reset |=> !retrain || in_reset
  );

  assert_link_control_retrain_cleared_by_train_error: assert property (
      retrain && st == LT_TRAINERROR && !retrain_written && !in_reset |=>
        !retrain || in_reset
  );

  cover_link_control_retrain_cleared_by_success: cover property (
      retrain_in_this_training && st == LT_PHYRETRAIN
          ##[1:$] $fell(retrain) && !in_reset &&
        link_up && st inside {LT_LINKINIT, LT_ACTIVE}
  );

  cover_link_control_retrain_cleared_by_train_error: cover property (
      retrain && st == LT_TRAINERROR ##1 !retrain
  );

endmodule

bind D2DAdapterRegsView link_control_fv #(
  .CONTROL_ADDRESS(15'(verif_cfg_pkg::LINK_CAPABILITY_BASE + 32'h4))
) u_link_control (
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
  .sb_resp_valid(dut.io_regs_sidebandRegTarget_resp_valid),
  .sb_resp_ready(dut.io_regs_sidebandRegTarget_resp_ready),
  .sb_resp_data(dut.io_regs_sidebandRegTarget_resp_bits_rdata),
  .sb_resp_unsupported(dut.io_regs_sidebandRegTarget_resp_bits_unsupported),
  .fdi_sts(proto_status_linkState), .rdi_sts(rdi_plStateSts),
  .st(phy_status_ltState),
  .training_fails(phy_status_trainingTimedout ||
                  phy_status_fatalTrainingError),
  .asks_down(proto_ctrl_requestLinkReset || proto_ctrl_requestDisable ||
             proto_ctrl_requestLinkError),
  .start(phy_ctrl_swStartLinkTraining), .retrain(proto_ctrl_requestRetrain));
