// Data clocks for one run. Each direction has its own rate, close to the
// control clock or far from it
class data_clock_plan extends uvm_object;
  realtime clock_period = 1ns;
  realtime transmit_period = 1ns;
  realtime receive_period = 1ns;
  int unsigned late_percent;

  // "with an edge at least every seven control clocks, 32 UI at 4 GT/s", which
  // the contract of the PHY guarantees for both of them
  localparam int unsigned SLOWEST_CLOCKS = 7;

  // At most four edges of the receive clock come in one control clock
  localparam int unsigned EDGES_MOST = 4;

  localparam int unsigned ALL_SAME_PERCENT = 8;
  localparam int unsigned LATE_EDGES_PERCENT = 50;
  localparam int unsigned ALWAYS = 100;
  localparam realtime RESOLUTION = 1ps;

  `uvm_object_utils(data_clock_plan)

  function new(string name = "");
    super.new(name);
  endfunction

  function void draw();
    transmit_period = draw_period();
    receive_period = draw_period();
    if ($urandom_range(ALWAYS - 1) < ALL_SAME_PERCENT) begin
      transmit_period = clock_period;
      receive_period = clock_period;
    end
    draw_late_edges();
  endfunction

  // For cases that only occur in the few clocks between two stalls
  function void keep_pace();
    transmit_period = clock_period;
    receive_period = clock_period;
  endfunction

  function void draw_late_edges();
    late_percent = 0;
    if ($urandom_range(ALWAYS - 1) < LATE_EDGES_PERCENT)
      late_percent = $urandom_range(ALWAYS);
  endfunction

  // Half a period is a whole number of steps of the simulator
  local function realtime draw_period();
    int unsigned usual = int'(clock_period / (2 * RESOLUTION));
    int unsigned least = usual / EDGES_MOST;
    int unsigned most = usual * SLOWEST_CLOCKS;
    int unsigned half;
    randcase
      1: half = usual;
      3: half = $urandom_range(usual + usual / 4, usual - usual / 4);
      3: half = $urandom_range(usual, least);
      5: half = $urandom_range(most, usual);
      1: half = least;
      1: half = most;
    endcase
    return 2 * RESOLUTION * half;
  endfunction

  // Then every edge of this clock or every edge of the control clock coincides
  // with an edge of the other
  function bit keeps_step(realtime period);
    int control = int'(clock_period / RESOLUTION);
    int data = int'(period / RESOLUTION);
    return control % data == 0 || data % control == 0;
  endfunction

  function realtime slowest_period();
    slowest_period = clock_period;
    if (transmit_period > slowest_period) slowest_period = transmit_period;
    if (receive_period > slowest_period) slowest_period = receive_period;
  endfunction

  virtual function string convert2string();
    return $sformatf("transmit %0.3f ns, receive %0.3f ns, late %0d percent",
                     transmit_period / 1ns, receive_period / 1ns,
                     late_percent);
  endfunction
endclass
