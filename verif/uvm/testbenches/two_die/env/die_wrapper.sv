// One die with its ports connected to the interfaces of the agents
module die_wrapper (
  clock_if clocks,
  tl_if    regs,
  tl_if    req,
  tl_if    mem,
  link_if  out,
  link_if  in,
  irq_if   irqs
);
`ifdef ANALOG_BUMPS
  localparam int BUMPS = 20;
  wire  [BUMPS-1:0] tx_bump, rx_bump;
  logic [BUMPS-1:0] tx_level;
  wire  [BUMPS-1:0] rx_level = {in.rx_clk_n, in.rx_clk_p, in.rx_track,
                                in.rx_valid, in.rx_data};
  for (genvar i = 0; i < BUMPS; i++) begin : bump
    tx_bump_level tx (.bump(tx_bump[i]), .level(tx_level[i]));
    rx_bump_level rx (.level(rx_level[i]), .bump(rx_bump[i]));
  end
  assign {out.tx_clk_n, out.tx_clk_p, out.tx_track, out.tx_valid,
          out.tx_data} = tx_level;
  `define DIE_TX_BUMP(signal, index) tx_bump[index]
  `define DIE_RX_BUMP(signal, index) rx_bump[index]
`else
  `define DIE_TX_BUMP(signal, index) out.signal
  `define DIE_RX_BUMP(signal, index) in.signal
`endif

  ucie_die u_die (
    .clock                    (clocks.clk_chip),
    .reset                    (clocks.chip_reset),
    .irq_0_0                  (irqs.link_event),
    .irq_0_1                  (irqs.link_error),
    .irq_0_2                  (irqs.training),
    .irq_0_3                  (irqs.pl_error),
    .reg_0_a_ready            (regs.a_ready),
    .reg_0_a_valid            (regs.a_valid),
    .reg_0_a_bits_opcode      (regs.a_opcode),
    .reg_0_a_bits_size        (regs.a_size),
    .reg_0_a_bits_source      (regs.a_source[0]),
    .reg_0_a_bits_address     (regs.a_address),
    .reg_0_a_bits_mask        (regs.a_mask),
    .reg_0_a_bits_data        (regs.a_data),
    .reg_0_a_bits_param       (3'd0),
    .reg_0_a_bits_corrupt     (1'b0),
    .reg_0_d_ready            (regs.d_ready),
    .reg_0_d_valid            (regs.d_valid),
    .reg_0_d_bits_opcode      (regs.d_opcode),
    .reg_0_d_bits_size        (regs.d_size),
    .reg_0_d_bits_source      (regs.d_source[0]),
    .reg_0_d_bits_data        (regs.d_data),
    .reg_0_d_bits_denied      (regs.d_denied),
    .reg_0_d_bits_corrupt     (regs.d_corrupt),
    .reg_0_d_bits_param       (),
    .reg_0_d_bits_sink        (),
    .req_0_a_ready            (req.a_ready),
    .req_0_a_valid            (req.a_valid),
    .req_0_a_bits_opcode      (req.a_opcode),
    .req_0_a_bits_size        (req.a_size),
    .req_0_a_bits_source      (req.a_source),
    .req_0_a_bits_address     (req.a_address[15:0]),
    .req_0_a_bits_mask        (req.a_mask),
    .req_0_a_bits_data        (req.a_data),
    .req_0_a_bits_param       (3'd0),
    .req_0_a_bits_corrupt     (1'b0),
    .req_0_d_ready            (req.d_ready),
    .req_0_d_valid            (req.d_valid),
    .req_0_d_bits_opcode      (req.d_opcode),
    .req_0_d_bits_size        (req.d_size),
    .req_0_d_bits_source      (req.d_source),
    .req_0_d_bits_data        (req.d_data),
    .req_0_d_bits_denied      (req.d_denied),
    .req_0_d_bits_corrupt     (req.d_corrupt),
    .req_0_d_bits_param       (),
    .req_0_d_bits_sink        (),
    .mem_0_a_ready            (mem.a_ready),
    .mem_0_a_valid            (mem.a_valid),
    .mem_0_a_bits_opcode      (mem.a_opcode),
    .mem_0_a_bits_size        (mem.a_size),
    .mem_0_a_bits_source      (mem.a_source),
    .mem_0_a_bits_address     (mem.a_address[15:0]),
    .mem_0_a_bits_mask        (mem.a_mask),
    .mem_0_a_bits_data        (mem.a_data),
    .mem_0_a_bits_param       (),
    .mem_0_a_bits_corrupt     (),
    .mem_0_d_ready            (mem.d_ready),
    .mem_0_d_valid            (mem.d_valid),
    .mem_0_d_bits_opcode      (mem.d_opcode),
    .mem_0_d_bits_size        (mem.d_size),
    .mem_0_d_bits_source      (mem.d_source),
    .mem_0_d_bits_data        (mem.d_data),
    .mem_0_d_bits_denied      (mem.d_denied),
    .mem_0_d_bits_corrupt     (mem.d_corrupt),
    .mem_0_d_bits_param       (2'd0),
    .mem_0_d_bits_sink        (1'b0),
    .io_phy_txData_0          (`DIE_TX_BUMP(tx_data[0], 0)),
    .io_phy_txData_1          (`DIE_TX_BUMP(tx_data[1], 1)),
    .io_phy_txData_2          (`DIE_TX_BUMP(tx_data[2], 2)),
    .io_phy_txData_3          (`DIE_TX_BUMP(tx_data[3], 3)),
    .io_phy_txData_4          (`DIE_TX_BUMP(tx_data[4], 4)),
    .io_phy_txData_5          (`DIE_TX_BUMP(tx_data[5], 5)),
    .io_phy_txData_6          (`DIE_TX_BUMP(tx_data[6], 6)),
    .io_phy_txData_7          (`DIE_TX_BUMP(tx_data[7], 7)),
    .io_phy_txData_8          (`DIE_TX_BUMP(tx_data[8], 8)),
    .io_phy_txData_9          (`DIE_TX_BUMP(tx_data[9], 9)),
    .io_phy_txData_10         (`DIE_TX_BUMP(tx_data[10], 10)),
    .io_phy_txData_11         (`DIE_TX_BUMP(tx_data[11], 11)),
    .io_phy_txData_12         (`DIE_TX_BUMP(tx_data[12], 12)),
    .io_phy_txData_13         (`DIE_TX_BUMP(tx_data[13], 13)),
    .io_phy_txData_14         (`DIE_TX_BUMP(tx_data[14], 14)),
    .io_phy_txData_15         (`DIE_TX_BUMP(tx_data[15], 15)),
    .io_phy_txValid           (`DIE_TX_BUMP(tx_valid, 16)),
    .io_phy_txTrack           (`DIE_TX_BUMP(tx_track, 17)),
    .io_phy_txClkP            (`DIE_TX_BUMP(tx_clk_p, 18)),
    .io_phy_txClkN            (`DIE_TX_BUMP(tx_clk_n, 19)),
    .io_phy_sbTxClk           (out.tx_sb_clk),
    .io_phy_sbTxData          (out.tx_sb_data),
    .io_phy_rxData_0          (`DIE_RX_BUMP(rx_data[0], 0)),
    .io_phy_rxData_1          (`DIE_RX_BUMP(rx_data[1], 1)),
    .io_phy_rxData_2          (`DIE_RX_BUMP(rx_data[2], 2)),
    .io_phy_rxData_3          (`DIE_RX_BUMP(rx_data[3], 3)),
    .io_phy_rxData_4          (`DIE_RX_BUMP(rx_data[4], 4)),
    .io_phy_rxData_5          (`DIE_RX_BUMP(rx_data[5], 5)),
    .io_phy_rxData_6          (`DIE_RX_BUMP(rx_data[6], 6)),
    .io_phy_rxData_7          (`DIE_RX_BUMP(rx_data[7], 7)),
    .io_phy_rxData_8          (`DIE_RX_BUMP(rx_data[8], 8)),
    .io_phy_rxData_9          (`DIE_RX_BUMP(rx_data[9], 9)),
    .io_phy_rxData_10         (`DIE_RX_BUMP(rx_data[10], 10)),
    .io_phy_rxData_11         (`DIE_RX_BUMP(rx_data[11], 11)),
    .io_phy_rxData_12         (`DIE_RX_BUMP(rx_data[12], 12)),
    .io_phy_rxData_13         (`DIE_RX_BUMP(rx_data[13], 13)),
    .io_phy_rxData_14         (`DIE_RX_BUMP(rx_data[14], 14)),
    .io_phy_rxData_15         (`DIE_RX_BUMP(rx_data[15], 15)),
    .io_phy_rxValid           (`DIE_RX_BUMP(rx_valid, 16)),
    .io_phy_rxTrack           (`DIE_RX_BUMP(rx_track, 17)),
    .io_phy_rxClkP            (`DIE_RX_BUMP(rx_clk_p, 18)),
    .io_phy_rxClkN            (`DIE_RX_BUMP(rx_clk_n, 19)),
    .io_phy_sbRxClk           (in.rx_sb_clk),
    .io_phy_sbRxData          (in.rx_sb_data),
    .io_phy_bypassClk         (clocks.clk_bypass),
    .io_phy_digitalBypassClk  (clocks.clk_slow_bypass),
    .io_phy_sidebandBypassClk (clocks.clk_slow_bypass),
    .io_phy_refClk            (clocks.clk_ref),
    .io_debug_mux0            (),
    .io_debug_mux1            (),
    .io_debug_txData          ()
  );

  // Register port has one source bit, and the memory port has only the
  // address bits of its region
  assign regs.d_source[$bits(regs.d_source)-1:1] = '0;
  assign mem.a_address[$bits(mem.a_address)-1:16] = '0;

  // Clock block that applies a new phase without stopping the clock, as the
  // spec requires for a free running clock. The clock block of the chip closes
  // its gate for each new phase. A phase write never changes the rate, so the
  // stops for a new rate remain. Only for the ideal PHY, which has no divider
  // that this could disturb.
  always @(u_die.ucie.clkRegs.applyBusy, u_die.ucie.clkRegs.applyFull)
    if (clocks.steady) begin
      if (u_die.ucie.clkRegs.applyBusy === 1'b1 &&
          u_die.ucie.clkRegs.applyFull === 1'b0) begin
        force u_die.ucie.clkRegs.cfgGate        = 1'b0;
        force u_die.ucie.clkRegs.cfgTxClkGenRst = 1'b0;
        clocks.steady_moves++;
      end else begin
        release u_die.ucie.clkRegs.cfgGate;
        release u_die.ucie.clkRegs.cfgTxClkGenRst;
      end
    end

  warning_window #(.NAME("chip_reset")) u_reset_window (
    .is_open (clocks.chip_reset)
  );
endmodule
