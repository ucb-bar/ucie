// Assumptions of the two 68B path checkers on the gates and the format in use,
// proven where the Adapter's mainband drives them. Those on the FDI user aren't
// included.

module flit68_tx_driver_props (
  input logic clk,
  input logic rst,
  input logic on,
  input logic open,
  input logic busy,
  input logic retry_on,
  input logic retry_run,
  input logic [2:0] retry_may,
  input logic [5:0] fill_nops
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  assert_flit_68b_tx_settings_stable_while_open_or_busy: assert property (
      ##1 !$stable({on, retry_on, fill_nops}) |->
      !open && $past(!open && !busy)
  );

  // Payload flit is the only kind that starts without Retry
  assert_flit_68b_tx_payload_always_allowed_without_retry: assert property (
      on && !retry_on |-> retry_may == 3'b001 && retry_run == open
  );

  assert_flit_68b_tx_new_flits_allowed_only_while_open: assert property (retry_run |-> open && on);

endmodule

bind Flit68Tx flit68_tx_driver_props u_driver (
  .clk(clock), .rst(reset), .on(io_on), .open(io_open), .busy(io_busy),
  .retry_on(io_retryOn), .retry_run(io_retry_run),
  .retry_may({io_retry_may_nop, io_retry_may_replay, io_retry_may_payload}),
  .fill_nops(io_fillNops));

module flit68_rx_driver_props (
  input logic clk,
  input logic rst,
  input logic on,
  input logic open,
  input logic retry_on,
  input logic epoch,
  input logic number_rst
);

  default clocking cb @(posedge clk); endclocking

  // Closed gate holds the receiver in reset, so all state of a Link is
  // cleared before the format or Retry can change
  assert_flit_68b_rx_settings_stable: assert property (disable iff (rst)
    ##1 $stable({on, retry_on, epoch}));

  assert_flit_68b_rx_shut_during_number_reset: assert property (
      disable iff (1'b0) number_rst |-> !open
  );

  assert_flit_68b_rx_shut_in_reset: assert property (disable iff (1'b0) rst |-> !open);

endmodule

bind Flit68Rx flit68_rx_driver_props u_driver (
  .clk(clock), .rst(reset), .on(io_on), .open(io_open),
  .retry_on(io_retry_on), .epoch(io_retry_epoch),
  .number_rst(io_retry_reset));
