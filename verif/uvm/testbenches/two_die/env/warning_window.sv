// Logs when the clock tile of a die may warn about its clocks, for the entries
// of `expected_warnings` in testbench.yaml. The chip's reset may occur at any
// time and resets all logic behind the open gate. With the gate shut the
// dividers have no effect on this logic, even while the main clock changes.
module warning_window #(
  parameter string NAME = ""
) (
  input logic is_open
);
  import uvm_pkg::*;
  `include "uvm_macros.svh"

  // Path up to the second dot identifies the die
  function automatic string die_of(string path);
    int dots = 0;
    foreach (path[i])
      if (path[i] == "." && ++dots == 2) return path.substr(0, i - 1);
    return path;
  endfunction

  always @(is_open) begin
    // Conditional expression with two literals would pad the shorter one
    automatic string change = "closes";
    if (is_open === 1'b1) change = "opens";
    `uvm_info("warning_window", $sformatf("%s %s %s", die_of($sformatf("%m")),
                                          NAME, change), UVM_LOW)
  end
endmodule

// Clock passes as long as one of the two gates is open. A gate with an
// unknown value doesn't count as shut.
bind global_delayline_gate warning_window #(.NAME("tx_clock_gate_shut"))
  u_gate_window (.is_open(en_sync5 === 1'b0 && q_sync2 === 1'b0));
