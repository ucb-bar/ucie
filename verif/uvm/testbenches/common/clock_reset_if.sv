// 1 GHz clock and a reset that a test may repeat
interface clock_reset_if;
  timeunit 1ns;
  timeprecision 1ps;

  localparam realtime HALF_PERIOD = 0.5ns;
  localparam int unsigned RESET_CLOCKS = 10;

  logic clock = 0;
  logic reset = 1;

  // Reset of the controller by software, which keeps the values of the
  // registers. On the chip a flop drives this reset. A top with that flop
  // drives controller_reset from controller_reset_next
  logic controller_reset_next = 0;
  logic controller_reset = 0;

  // For interfaces with a clock for each data direction. Both are the control
  // clock until a test separates them
  wire transmit_clock;
  wire receive_clock;

  logic free_transmit_clock = 0;
  logic free_receive_clock = 0;
  realtime transmit_half_period = HALF_PERIOD;
  realtime receive_half_period = HALF_PERIOD;
  logic is_separate = 0;

  always #HALF_PERIOD clock = !clock;
  always #(transmit_half_period) free_transmit_clock = !free_transmit_clock;
  always #(receive_half_period) free_receive_clock = !free_receive_clock;

  // PHY's receive clock before its gate. The gate is open while the clock
  // runs or a word waits. If the top doesn't connect word_waits, the gate is
  // always open
  wire receive_clock_source;
  wire word_waits;
  logic receive_clock_runs = 1;
  logic gate_is_open;

  // The same for the transmit clock. A top reports when the clock is needed,
  // which is in Active and during a stall. One more edge follows after that
  wire transmit_clock_source;
  wire transmit_is_needed;
  logic transmit_clock_runs = 1;
  logic transmit_was_needed = 0;
  logic transmit_gate_is_open;

  // Set by a model that waits for clock edges, which keeps the clock running
  logic transmit_is_awaited = 0;

  // Need ends with the link, so no edge is due during a reset
  wire in_reset = reset || controller_reset;

  assign transmit_clock_source = is_separate ? free_transmit_clock : clock;
  assign transmit_clock = transmit_clock_source && transmit_gate_is_open;
  assign receive_clock_source = is_separate ? free_receive_clock : clock;
  assign receive_clock = receive_clock_source && gate_is_open;

  // Only for the testbenches, to distinguish a single edge from a running clock
  int unsigned receive_edges = 0;
  always @(posedge receive_clock) receive_edges++;
  int unsigned transmit_edges = 0;
  always @(posedge transmit_clock) transmit_edges++;

  always_latch
    if (!receive_clock_source)
      gate_is_open = receive_clock_runs || word_waits !== 0;

  always_latch
    if (!transmit_clock_source)
      transmit_gate_is_open = transmit_clock_runs || transmit_is_awaited ||
                              transmit_is_needed !== 0 || transmit_was_needed;

  // Need that starts and ends between two edges counts as well
  always @(posedge transmit_clock or posedge transmit_is_needed or
           posedge in_reset)
    if (in_reset) transmit_was_needed <= 0;
    else transmit_was_needed <= transmit_is_needed === 1;

  initial apply_reset();

  function void separate_clocks(realtime transmit_half, realtime receive_half);
    transmit_half_period = transmit_half;
    receive_half_period = receive_half;
    is_separate = 1;
  endfunction

  // Lengthens one half period by the shift, so every later edge is delayed by
  // the same time. The 1ps delays avoid a race with the always block that reads
  // the half period
  task shift_transmit_clock(realtime shift);
    @(free_transmit_clock);
    #1ps transmit_half_period += shift;
    @(free_transmit_clock);
    #1ps transmit_half_period -= shift;
  endtask

  // Test may call this in the time step of a clock edge, and that edge
  // doesn't count. Otherwise a reset of one clock would have no effect
  task apply_reset(int unsigned clocks = RESET_CLOCKS);
    reset <= 1;
    @(negedge clock);
    repeat (clocks) @(posedge clock);
    reset <= 0;
  endtask

  task apply_controller_reset(int unsigned clocks);
    @(posedge clock);
    controller_reset_next <= 1;
    repeat (clocks) @(posedge clock);
    controller_reset_next <= 0;
    @(posedge clock);
  endtask
endinterface
