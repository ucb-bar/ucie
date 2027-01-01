// crc_injection proves the injection of CRC errors, and the targets of the two
// transmit paths prove the effect of the mask on a flit. This module checks
// that each path receives the mask and that the end of its flits is reported.

module adapter_mainband_injection_props
  import verif_cfg_pkg::*;
(
  input logic clk,
  input logic tx_clk,
  input logic rst,
  input logic dom_rst,
  input logic [1:0] enable,
  input logic [1:0] count,
  input logic busy,
  input logic is_raw,
  input logic [2:0] flip,
  input logic free,
  input logic done
);

  default disable iff (rst || dom_rst);

  localparam bit HAS_68B = FORMATS[2];
  wire [2:0] flip_256b = AdapterMainbandView.dut.flitTx.io_injection_flip;
  wire free_256b = AdapterMainbandView.dut.flitTx.io_injection_free;
  wire done_256b = AdapterMainbandView.dut.flitTx.io_injection_done;
  logic [2:0] flip_68b;
  logic free_68b, done_68b;
  if (HAS_68B) begin : g_68b
    assign flip_68b = AdapterMainbandView.dut.flit68Tx.io_injection_flip;
    assign free_68b = AdapterMainbandView.dut.flit68Tx.io_injection_free;
    assign done_68b = AdapterMainbandView.dut.flit68Tx.io_injection_done;
  end else assign {flip_68b, free_68b, done_68b} = {flip, 2'b10};

  assert_adapter_mainband_injection_reaches_transmit_path: assert property (
    @(posedge tx_clk)
    flip_256b == flip && flip_68b == flip);

  assert_adapter_mainband_flit_done_from_either_path: assert property (
    @(posedge tx_clk)
    done == (done_256b || done_68b));

  assert_adapter_mainband_injection_allowed_with_paths_free: assert property (
    @(posedge tx_clk)
    free == (free_256b && free_68b));

  // crc_injection assumes this
  assert_adapter_mainband_flit_done_implies_injection_allowed: assert property (
    @(posedge tx_clk) done |-> free);

  assert_adapter_mainband_injection_setting_matches_registers: assert property (
    @(posedge clk)
    AdapterMainbandView.dut.injection.io_regs_enable == enable &&
    AdapterMainbandView.dut.injection.io_regs_count == count);

  assert_adapter_mainband_injection_not_busy_in_raw: assert property (
    @(posedge clk) is_raw |-> !busy);

  cover_adapter_mainband_injected_flit_sent: cover property (@(posedge tx_clk)
    done && flip != 0 ##1 done [->1]);

endmodule
