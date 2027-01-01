// Runtime Link Test handshake. A write of Start sets Busy and hardware
// clears Start. Busy ends after the next retrain has performed the request. The
// remote may write Start over the sideband.

module runtime_link_test_fv
  import spec_ltsm_pkg::*;
#(
  // Runtime Link Test Control register
  parameter logic [14:0] BASE_ADDRESS
) (
  input logic clk,
  input logic rst,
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

  // Accesses of the remote
  input logic remote_valid,
  input logic remote_ready,
  input logic remote_write,
  input logic remote_is_64,
  input logic [23:0] remote_address,
  input logic [7:0] remote_be,
  input logic [63:0] remote_data,

  input logic [3:0] st,
  input logic busy,
  input logic request_done,
  input logic training_failed,
  input logic repair,
  input logic [6:0] repair_id,
  input logic stuck_at,
  input logic control_changed
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // TileLink opcode for a read
  localparam logic [2:0] GET = 3'd4;

  // Start in the control register, and Busy in the status register behind it
  localparam int START_BIT = 6, BUSY_BIT = 0;
  localparam logic [12:0] CONTROL_WORD = BASE_ADDRESS[14:2],
      STATUS_WORD = CONTROL_WORD + 13'd2;

  wire bus_accepted = a_valid && a_ready;
  wire control_read =
    bus_accepted && a_opcode == GET && a_address[14:2] == CONTROL_WORD;
  wire status_read = bus_accepted && a_opcode == GET &&
      a_address[14:2] == STATUS_WORD;

  wire remote_aligned = remote_address[1:0] == '0 &&
                        !(remote_is_64 && remote_address[2]);
  wire start_written =
    bus_accepted && a_opcode != GET && a_address[14:2] == CONTROL_WORD &&
        a_mask[0] &&
      a_data[START_BIT] ||
    remote_valid && remote_ready && remote_write && remote_aligned &&
      remote_address[23:2] == 22'(CONTROL_WORD) && remote_be[0] &&
      remote_data[START_BIT];

  // Software reset of the registers cancels the request. A controller reset
  // does not, as no retrain has attempted it.
  logic past_valid;
  always_ff @(posedge clk) past_valid <= !rst;

  ////////////////
  // Assertions //
  ////////////////
  // Start sets Busy, also if Busy was set or ends in the same cycle
  assert_runtime_link_test_start_sets_busy: assert property (
      start_written && !link_rst |=> busy
  );

  // Only Start sets Busy
  assert_runtime_link_test_busy_only_after_start: assert property (
      past_valid && $rose(busy) |-> $past(start_written)
  );

  // Hardware clears Start once Busy is set, so it reads 1 for one cycle at most
  assert_runtime_link_test_start_reads_1_for_one_cycle: assert property (
      past_valid && control_read && d_valid && d_data[START_BIT] |->
        $past(start_written)
  );

  // Busy ends with the attempt, either when LINKSPEED has performed it or when
  // the retrain that took the request has ended in ACTIVE, TRAINERROR or RESET.
  // A retrain takes the request that is pending at its start. A later request
  // waits for the next one, and a failure before any retrain does not count as
  // an attempt.
  logic [3:0] ltsm_state_q;
  logic request_pending_q, request_taken, training_failed_q;
  always_ff @(posedge clk) begin
    ltsm_state_q <= st;
    request_pending_q <= !rst && !link_rst && busy && !start_written;
    training_failed_q <= !rst && training_failed;
  end
  wire retrain_end_state = st inside {LT_ACTIVE, LT_TRAINERROR, LT_RESET};
  wire retrain_takes_request = st == LT_PHYRETRAIN &&
      ltsm_state_q != LT_PHYRETRAIN && request_pending_q;
  wire request_in_retrain = request_taken || retrain_takes_request;
  always_ff @(posedge clk) begin
    if (rst || link_rst || start_written || retrain_end_state) begin
      request_taken <= 1'b0;
    end else if (retrain_takes_request) request_taken <= 1'b1;
  end
  wire attempt_over = request_done || request_in_retrain && retrain_end_state;

  assert_runtime_link_test_busy_ends_after_attempt: assert property (
      busy && !start_written && attempt_over |=> !busy
  );

  // Nothing else ends Busy. A request made while the Link is down waits for the
  // next retrain, even across a controller reset.
  assert_runtime_link_test_busy_held_until_attempt_over: assert property (
      past_valid && $fell(busy) |-> $past(link_rst || attempt_over)
  );

  // LINKSPEED requests another retrain if the control register has changed
  // "relative to the values at previous PHYRETRAIN entry". The LTSM encodes the
  // values of the cycle before PHYRETRAIN.
  wire [8:0] repair_controls = {repair, repair_id, stuck_at};
  logic [8:0] repair_controls_q, controls_at_entry;
  logic retrain_entry_seen;
  always_ff @(posedge clk) begin
    repair_controls_q <= repair_controls;
    if (rst || controller_rst) retrain_entry_seen <= 1'b0;
    else if (st == LT_PHYRETRAIN && ltsm_state_q != LT_PHYRETRAIN) begin
      {retrain_entry_seen, controls_at_entry} <= {1'b1, repair_controls_q};
    end
  end

  assert_runtime_link_test_control_change_seen: assert property (
      retrain_entry_seen && !controller_rst && st == LT_MBTRAIN |->
        control_changed == (repair_controls != controls_at_entry)
  );

  assert_runtime_link_test_status_reads_busy: assert property (
      status_read |-> d_valid && d_data[BUSY_BIT] == busy
  );

  ////////////
  // Covers //
  ////////////
  cover_runtime_link_test_start_read_as_1: cover property (
      control_read && d_valid && d_data[START_BIT]
  );

  cover_runtime_link_test_ends_on_request_done: cover property (
      busy && request_done ##1 !busy
  );

  cover_runtime_link_test_ends_in_train_error: cover property (
      busy && !request_done && training_failed && st == LT_TRAINERROR ##1 !busy
  );

  // First training fails while the request is pending
  cover_runtime_link_test_kept_over_training_failure: cover property (
      busy && st == LT_SBINIT && training_failed && !training_failed_q &&
          !start_written
      ##1 (busy && !start_written) [*1:12] ##0 busy && request_done ##1 !busy
  );

  // Start written in a retrain that ends before it attempts the request
  cover_runtime_link_test_written_during_retrain: cover property (
      start_written && st == LT_PHYRETRAIN ##1
      !start_written && st == LT_PHYRETRAIN ##1
      !start_written [*1:12] ##0 st == LT_ACTIVE ##1 !start_written ##1
      !start_written && busy
  );

  // Remote or the Adapter ends the retrain without a local failure
  cover_runtime_link_test_retrain_cut_off: cover property (
      busy && request_in_retrain && !training_failed && !request_done ##1
      st == LT_TRAINERROR && !training_failed && !request_done ##1 !busy
  );

  // Start written while the Link is down after a failure
  cover_runtime_link_test_written_while_link_down: cover property (
      start_written && training_failed && training_failed_q ##1 busy [*3]
  );

  // Same after a failed retrain, up to RESET
  logic retrain_failed, start_after_failed_retrain;
  always_ff @(posedge clk) begin
    if (rst || st inside {LT_ACTIVE, LT_RESET}) retrain_failed <= 1'b0;
    else if (st == LT_PHYRETRAIN) retrain_failed <= 1'b1;
    if (rst || st == LT_PHYRETRAIN) start_after_failed_retrain <= 1'b0;
    else if (start_written && retrain_failed && st == LT_TRAINERROR) begin
      start_after_failed_retrain <= 1'b1;
    end
  end

  cover_runtime_link_test_written_after_failed_retrain: cover property (
      start_after_failed_retrain && st == LT_RESET ##2 busy
  );

  cover_runtime_link_test_written_in_controller_reset: cover property (
      start_written && controller_rst && !link_rst ##1
      !controller_rst [*3] ##0 busy
  );

  // Request is kept over a controller reset and tried after it
  cover_runtime_link_test_kept_over_controller_reset: cover property (
      busy && st == LT_ACTIVE ##1 controller_rst && !start_written ##1
      (!controller_rst && !start_written) [*1:12] ##0
      busy && request_done ##1 !busy
  );

  // Request that a retrain has begun ends with that Link
  cover_runtime_link_test_ended_by_controller_reset: cover property (
      busy && request_in_retrain && !start_written ##1
      controller_rst && !training_failed && !request_done && !start_written ##1
      !controller_rst && !training_failed && !request_done ##[0:2] !busy
  );

  // Start written in the last cycle before the retrain, too late for its
  // encoding
  cover_runtime_link_test_written_before_retrain_entry: cover property (
      start_written && st == LT_ACTIVE ##1 st == LT_PHYRETRAIN ##[1:4]
      st == LT_MBTRAIN && control_changed
  );

  cover_runtime_link_test_written_as_busy_ends: cover property (
      start_written && busy && request_done ##1 busy
  );

  cover_runtime_link_test_written_by_remote: cover property (
      start_written && remote_valid && !a_valid ##1 busy
  );

endmodule

bind D2DAdapterRegsView runtime_link_test_fv #(
  .BASE_ADDRESS(15'(verif_cfg_pkg::LINK_TEST_BASE))
) u_link_test (
  .clk, .rst(dom_rst), .link_rst(ctrl_linkReset), .controller_rst,
  .a_valid(bus_a_valid), .a_ready(bus_a_ready), .a_opcode(bus_a_bits_opcode),
  .a_address(bus_a_bits_address), .a_mask(bus_a_bits_mask),
  .a_data(bus_a_bits_data), .d_valid(bus_d_valid), .d_data(bus_d_bits_data),
  .remote_valid(dut.io_regs_sidebandRegTarget_req_valid),
  .remote_ready(dut.io_regs_sidebandRegTarget_req_ready),
  .remote_write(dut.io_regs_sidebandRegTarget_req_bits_write),
  .remote_is_64(dut.io_regs_sidebandRegTarget_req_bits_is64),
  .remote_address(dut.io_regs_sidebandRegTarget_req_bits_logicalOffset),
  .remote_be(dut.io_regs_sidebandRegTarget_req_bits_be),
  .remote_data(dut.io_regs_sidebandRegTarget_req_bits_wdata),
  .st(phy_status_ltState), .busy(phy_ctrl_runtimeLinkCtrlBusyBit),
  .request_done(phy_status_clearRuntimeLinkCtrlBusyBit),
  .training_failed(phy_status_trainingTimedout ||
                   phy_status_fatalTrainingError),
  .repair(phy_ctrl_runtimeRequestForRepair),
  .repair_id(phy_ctrl_runtimeLaneRepairId),
  .stuck_at(phy_ctrl_injectStuckAt),
  .control_changed(phy_ctrl_changeInRuntimeLinkCtrlRegsDetected));
