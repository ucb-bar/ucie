// Build with one clock has no ports for the other two. The tag and the
// cycle from which everything cooperates are undriven, so any value is covered.
bind D2DAdapterView d2d_adapter_fv u_fv (
  .tx_clk(clk), .rx_clk(clk), .tracked_tag(), .watched_enables(), .settled(),
  .regs_play_along(), .credits_anew(),
  .alike_inside(u_inv_way_layer.alike_here || u_inv_way_remote.alike_here),
  .alike_to_remote(u_inv_mine.alike_inside), .watch_begins(),
  .mailbox_timeouts(dut.d2dSideband.mailbox.timeoutStreak), .*);
