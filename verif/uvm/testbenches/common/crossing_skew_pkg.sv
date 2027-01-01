// How often a synchronizer output is late by one edge. A real flop may be late
// if its input changes at the clock edge. In plain simulation every crossing is
// on time
package crossing_skew_pkg;
  timeunit 1ns;
  timeprecision 1ps;

  localparam int unsigned ALWAYS = 100;

  int unsigned late_percent = 0;
  int unsigned late_edges = 0;

  function automatic bit is_late();
    return $urandom_range(ALWAYS - 1) < late_percent;
  endfunction
endpackage
