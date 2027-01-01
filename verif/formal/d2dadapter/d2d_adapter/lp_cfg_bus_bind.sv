// Checks what the Adapter sends on `lp_cfg` of RDI with the same rules that the
// sideband channel of the Physical Layer assumes there. Both use the bus
// checker of the channel, so neither side can have a rule that the other lacks.

bind D2DAdapterView sideband_bus_props #(
  .SENDER_IS_DUT(1'b1), .WIDTH(32), .CREDITS(32)
) u_lp_cfg (
  .clk, .rst(dom_rst), .valid(rdi_lpCfgVld), .bits(rdi_lpCfg),
  .credit_return(rdi_plCfgCrd), .first(), .last(), .packet(), .opcode(),
  .inside_packet(), .credits());

bind D2DAdapterView lp_cfg_bus_inv u_inv_bus (
  .clk, .rst(dom_rst), .bus_phase(u_lp_cfg.phase),
  .bus_opcode(u_lp_cfg.opcode_q), .bus_packet(u_lp_cfg.packet_q),
  .bus_credits(u_lp_cfg.credits), .word(u_fv.u_tx.word),
  .op_held(u_fv.u_tx.op_held), .held(u_fv.u_tx.held),
  .port_credits(u_fv.u_tx_port.credits), .out_busy(u_inv.out_busy),
  .out_packet(u_inv.out_packet));
