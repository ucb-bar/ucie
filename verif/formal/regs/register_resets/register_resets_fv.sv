// Controller reset must not change the registers, as software configures a
// link while it holds the controller in reset. The check runs on the chip's
// controller without the layers, and follows one arbitrary bus address.

module register_resets_fv (
  input logic clk,
  input logic rst,

  // Reset of the layers
  input logic controller_rst,

  // Software's bus
  input logic req_valid,
  input logic req_ready,
  input logic [2:0] req_opcode,
  input logic [21:0] req_address,
  input logic [7:0] req_mask,
  input logic [63:0] req_data,
  input logic rsp_valid,
  input logic rsp_ready,
  input logic [63:0] rsp_data,

  // Remote accesses the registers through the Adapter
  input logic remote_valid
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam logic [2:0] GET = 3'd4;

  // Register that holds the controller in reset
  localparam logic [12:0] CONTROL_INDEX =
      13'(verif_cfg_pkg::CONTROLLER_RST >> 3);

  // Register may take a few clocks to follow a write
  localparam int SETTLE_CYCLES = 4;

  wire [12:0] req_index = req_address[15:3];
  wire req_accepted = req_valid && req_ready;
  wire read_accepted = req_accepted && req_opcode == GET;
  wire write_accepted = req_accepted && req_opcode != GET;
  wire resp_accepted = rsp_valid && rsp_ready;

  // Any write except to the reset register may change a value, the remote's too
  wire register_disturbed = remote_valid ||
      (write_accepted && req_index != CONTROL_INDEX);

  logic [12:0] tracked_index;

  assume_register_reset_tracked_index_stable: assume property (
      ##1 $stable(tracked_index)
  );
  wire tracked_read = read_accepted && req_index == tracked_index &&
      tracked_index != CONTROL_INDEX;

  logic first_value_known, controller_reset_seen;
  logic [63:0] first_value;
  logic [2:0] cycles_since_disturbed;

  // Response belongs to the pending request, or else to the request of this
  // cycle. The first read of the address defines the value of later reads.
  logic resp_pending, first_read_pending, later_read_pending;
  wire is_first = resp_pending ? first_read_pending
                        : tracked_read && !first_value_known &&
                            cycles_since_disturbed == 3'(SETTLE_CYCLES);
  wire is_later = resp_pending ? later_read_pending : tracked_read &&
      first_value_known;
  always_ff @(posedge clk) begin
    if (rst) begin
      resp_pending <= 1'b0;
      first_read_pending <= 1'b0;
      later_read_pending <= 1'b0;
      first_value_known <= 1'b0;
      controller_reset_seen <= 1'b0;
      cycles_since_disturbed <= '0;
    end else begin
      resp_pending <= (resp_pending || req_accepted) && !resp_accepted;
      if (req_accepted) begin
        first_read_pending <= is_first;
        later_read_pending <= is_later;
      end
      if (resp_accepted && is_first && !register_disturbed) begin
        first_value_known <= 1'b1;
        first_value <= rsp_data;
      end
      if (first_value_known && $rose(controller_rst)) begin
        controller_reset_seen <= 1'b1;
      end
      if (cycles_since_disturbed != 3'(SETTLE_CYCLES)) begin
        cycles_since_disturbed <= cycles_since_disturbed + 3'd1;
      end
      if (register_disturbed) begin
        first_read_pending <= 1'b0;
        later_read_pending <= 1'b0;
        first_value_known <= 1'b0;
        controller_reset_seen <= 1'b0;
        cycles_since_disturbed <= '0;
      end
    end
  end

  // One request at a time, so it's clear which request a response belongs to
  assert_register_reset_resp_only_when_pending: assert property (
      rsp_valid |-> resp_pending || req_accepted
  );

  assert_register_reset_one_request_pending: assert property (
      resp_pending |-> !req_ready
  );

  assert_register_reset_controller_reset_register_written: assert property (
      write_accepted && req_index == CONTROL_INDEX && req_mask[0] |=>
        controller_rst == $past(req_data[0])
  );

  assert_register_reset_value_kept: assert property (
      resp_accepted && is_later |-> rsp_data == first_value
  );

  cover_register_reset_read_after_controller_reset: cover property (
      resp_accepted && is_later && controller_reset_seen && !controller_rst &&
          first_value != '0
  );

  // Software has written it before
  cover_register_reset_written_value_kept: cover property (
      (write_accepted && req_index == tracked_index && &req_mask) ##[1:20]
      (resp_accepted && is_later && controller_reset_seen && first_value != '0)
  );

endmodule

bind ChipControllerView register_resets_fv u_fv (
  .clk,
  .rst,
  .controller_rst(controller.ucieDigital_logicalPhy.reset),
  .req_valid(bus_a_valid),
  .req_ready(bus_a_ready),
  .req_opcode(bus_a_bits_opcode),
  .req_address(bus_a_bits_address),
  .req_mask(bus_a_bits_mask),
  .req_data(bus_a_bits_data),
  .rsp_valid(bus_d_valid),
  .rsp_ready(bus_d_ready),
  .rsp_data(bus_d_bits_data),
  .remote_valid(
    controller.ucieDigital_regBridge.io_regs_sidebandRegTarget_req_valid)
);
