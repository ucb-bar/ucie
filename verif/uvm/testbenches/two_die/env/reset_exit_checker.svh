// Checks the conditions for a die to leave RESET, which appears on the wires as
// the pattern that wakes its remote. By then the PHY runs at 4 GT/s with a lock
// for this rate, and the receiver uses the remote's clock again. The check of
// the clock Lanes had replaced that clock with the local one.
class reset_exit_checker extends uvm_subscriber #(sb_packet);
  virtual phy_port_if phy_port_vif;

  // Longest clock switches before a pattern, to the local clock and back, since
  // a sequence last cleared them
  realtime recent_over;
  realtime recent_back;

  local int unsigned patterns;
  local int unsigned held;
  local int unsigned fast;
  local realtime     longest_back;

  `uvm_component_utils(reset_exit_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // Pattern repeats many times, so only the first error is reported
  function void write(sb_packet t);
    patterns++;
    if (phy_port_vif.over_after > recent_over)  recent_over  = phy_port_vif.over_after;
    if (phy_port_vif.back_after > recent_back)  recent_back  = phy_port_vif.back_after;
    if (phy_port_vif.back_after > longest_back) longest_back = phy_port_vif.back_after;
    if (phy_port_vif.switch_ack === 1'b1 || phy_port_vif.switch_req === 1'b1 ||
        phy_port_vif.switched_back > t.start_time) begin
      held++;
      if (held == 1)
        `uvm_error("switch_held", $sformatf(
          "expected no pattern at %0.3f us before the receive clock is back",
          t.start_time / 1us))
    end
    if (!phy_port_vif.at_slowest || phy_port_vif.slowest_since > t.start_time) begin
      fast++;
      if (fast == 1)
        `uvm_error("slowest_rate", $sformatf(
          "expected 4 GT/s and a lock at %0.3f us, rate code %0d, lock %b",
          t.start_time / 1us, phy_port_vif.own_rate, phy_port_vif.lock))
    end
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("reset_exit", $sformatf(
      {"%0d stretches of the pattern looked at, %0d on our own receive clock ",
       "and %0d without a lock at 4 GT/s, the clock was back after %0.3f us ",
       "at most"}, patterns, held, fast, longest_back / 1us), UVM_LOW)
  endfunction
endclass
