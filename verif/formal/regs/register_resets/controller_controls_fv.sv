// Checks reset values, writes and outputs of the controller's own controls
// beside the spec's registers, with software as the only writer. These controls
// decide whether the controller runs, so they must be right before training.

module controller_controls_fv #(
  parameter int CONTROL_COUNT = 7,

  // Bits of the widest one
  parameter int MAX_CONTROL_WIDTH = 10
) (
  input logic clk,
  input logic rst,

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

  // Value of each control at its user, in the order of the addresses
  input logic [CONTROL_COUNT-1:0][MAX_CONTROL_WIDTH-1:0] shown
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam logic [2:0] GET = 3'd4;
  localparam int BASE_ADDRESS = verif_cfg_pkg::CONTROLS_BASE;

  // Power is good after reset, and the controller stays in reset until software
  // releases it
  localparam logic [CONTROL_COUNT-1:0] RESET_BITS = 7'b000_1010;
  localparam int RETRIES_IDX = 2;

  wire req_accepted = req_valid && req_ready;
  wire write_accepted = req_accepted && req_opcode != GET;

  // One request is open at a time. register_resets_fv checks that.
  logic [63:0] expected_read_data;
  logic read_pending, resp_pending;
  wire [2:0] control_idx = req_address[5:3];
  wire is_control = req_address[15:6] == 10'(BASE_ADDRESS >> 6) &&
    control_idx < 3'(CONTROL_COUNT);

  for (genvar i = 0; i < CONTROL_COUNT; i++) begin : g_control
    localparam int CONTROL_BITS = i == RETRIES_IDX ? MAX_CONTROL_WIDTH : 1;
    localparam int CONTROL_BYTES = (CONTROL_BITS + 7) / 8;

    // Write without all bytes of a control is dropped, as documented
    wire control_written = write_accepted && is_control &&
        control_idx == 3'(i) &&
      &req_mask[CONTROL_BYTES-1:0];

    logic [MAX_CONTROL_WIDTH-1:0] expected_value;
    always_ff @(posedge clk) begin
      if (rst) expected_value <= MAX_CONTROL_WIDTH'(RESET_BITS[i]);
      else if (control_written) begin
        expected_value <= MAX_CONTROL_WIDTH'(req_data[CONTROL_BITS-1:0]);
      end
    end

    assert_controller_control_holds_last_write: assert property (
        shown[i] == expected_value
    );

    cover_controller_control_changed: cover property (
        shown[i] == MAX_CONTROL_WIDTH'(RESET_BITS[i])
            ##1 shown[i] != MAX_CONTROL_WIDTH'(RESET_BITS[i])
    );
  end

  // Read returns the value that the control holds at that moment, with zeros
  // above it
  wire control_read_accepted = req_accepted && req_opcode == GET && is_control;
  wire [63:0] read_value = 64'(shown[control_idx]);
  always_ff @(posedge clk) begin
    if (rst) begin
      resp_pending <= 1'b0;
      read_pending <= 1'b0;
      expected_read_data <= '0;
    end else begin
      resp_pending <= (resp_pending ||
          req_accepted) && !(rsp_valid && rsp_ready);
      if (req_accepted) begin
        read_pending <= control_read_accepted;
        expected_read_data <= read_value;
      end
    end
  end

  assert_controller_control_read_value: assert property (
      rsp_valid && (resp_pending ? read_pending : control_read_accepted) |->
        rsp_data == (resp_pending ? expected_read_data : read_value)
  );

  cover_controller_control_read_of_several_bits: cover property (
      rsp_valid && resp_pending && read_pending && $countones(rsp_data) > 1
  );

endmodule

// Addresses increase by 8 from linkReset on
bind ChipControllerView controller_controls_fv u_controls (
  .clk,
  .rst,
  .req_valid(bus_a_valid),
  .req_ready(bus_a_ready),
  .req_opcode(bus_a_bits_opcode),
  .req_address(bus_a_bits_address),
  .req_mask(bus_a_bits_mask),
  .req_data(bus_a_bits_data),
  .rsp_valid(bus_d_valid),
  .rsp_ready(bus_d_ready),
  .rsp_data(bus_d_bits_data),
  .shown({
    10'(pins_txEqFromPhyTest),
    10'(pins_rxTermFromPhyTest),
    10'(controller.ucieDigital_regBridge.io_ctrl_repairClkBypass),
    10'(controller.ucieDigital_logicalPhy.reset),
    10'(controller.ucieDigital_regBridge.io_ctrl_retryTrainingAmt),
    10'(controller.ucieDigital_regBridge.io_ctrl_pwrGood),
    10'(controller.ucieDigital_regBridge.io_ctrl_linkReset)
  })
);
