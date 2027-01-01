// Checks the origin of register writes. Some fields accept writes of the local
// die only, so a remote write must never be treated as a Protocol Layer write,
// nor the reverse. One arbitrary value of write data is tracked.

module request_origin_fv (
  input logic clk,
  input logic rst,

  // Packets as they leave the receivers of FDI and of RDI
  input logic fdi_valid,
  input logic fdi_ready,
  input logic [127:0] fdi_packet,
  input logic rdi_valid,
  input logic rdi_ready,
  input logic [127:0] rdi_packet,

  input logic req_valid,
  input logic req_ready,
  input logic req_remote,
  input logic req_write,
  input logic [63:0] req_data
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  logic [63:0] watched;

  // No reset, so the value is arbitrary and constant
  always_ff @(posedge clk) watched <= watched;

  logic from_fdi, from_rdi;
  always_ff @(posedge clk) begin
    if (rst) begin
      {from_fdi, from_rdi} <= '0;
    end else begin
      if (fdi_valid && fdi_ready && fdi_packet[127:64] == watched) begin
        from_fdi <= 1'b1;
      end
      if (rdi_valid && rdi_ready && rdi_packet[127:64] == watched) begin
        from_rdi <= 1'b1;
      end
    end
  end
  wire writes = req_valid && req_write && req_data == watched;

  // Data arrived from the side that the request names
  assert_request_origin_local_write_data_came_from_fdi: assert property (
      writes && !req_remote |-> from_fdi
  );

  assert_request_origin_remote_write_data_came_from_rdi: assert property (
      writes && req_remote |-> from_rdi
  );

  // With data from both sides
  cover_request_origin_local_write_data_came_from_fdi: cover property (
      writes && req_ready && !req_remote && from_rdi
  );

  cover_request_origin_remote_write_data_came_from_rdi: cover property (
      writes && req_ready && req_remote && from_fdi
  );

  cover_request_origin_only_protocol_layer: cover property (
      writes && req_ready && !req_remote && !from_rdi
  );

  cover_request_origin_only_remote: cover property (
      writes && req_ready && req_remote && !from_fdi
  );

endmodule

bind D2DSidebandModule request_origin_fv u_origin (
  .clk(clock), .rst(reset),
  .fdi_valid(sidebandChannel._fdiIntfNode_io_rxOut_valid),
  .fdi_ready(sidebandChannel.fdiIntfNode_io_rxOut_ready),
  .fdi_packet(sidebandChannel._fdiIntfNode_io_rxOut_bits),
  .rdi_valid(sidebandChannel._rdiIntfNode_io_rxOut_valid),
  .rdi_ready(sidebandChannel._switch_io_lowerLayer_from_ready),
  .rdi_packet(sidebandChannel._rdiIntfNode_io_rxOut_bits),
  .req_valid(io_regTarget_req_valid), .req_ready(io_regTarget_req_ready),
  .req_remote(io_regTarget_req_bits_remote),
  .req_write(io_regTarget_req_bits_write),
  .req_data(io_regTarget_req_bits_wdata));
