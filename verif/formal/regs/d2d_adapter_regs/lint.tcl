# Registers take chip_rst synchronously, and lint runs without the checker
# that assumes this initial reset. The bound counts steps, and every clock rises
# within three steps.
task -set <SL_AUTO_FORMAL_OVERFLOW>
assume -bound 3 -name lint_starts_in_reset chip_rst
assume -bound 3 -name lint_clocks_run_in_reset \
  {##1 $changed(clk) && $changed(tx_clk) && $changed(rx_clk)}
