// Control clock of the PHY logic, its reset, and the clock of the
// remote's sideband
interface testbench_clock_if;
  timeunit 1ns;
  timeprecision 100fs;

  // 800 MHz, equal for both dies but with different phases
  localparam realtime PERIOD = 1.25ns;
  localparam int unsigned RESET_CLOCKS = 20;
  localparam int unsigned PHASE_STEPS = 100;

  logic clock = 0;
  logic reset = 1;
  logic remote_clock = 0;

  initial begin
    #(PERIOD / 2);
    forever #(PERIOD / 2) clock = !clock;
  end

  initial begin
    #($urandom_range(PHASE_STEPS) * PERIOD / PHASE_STEPS);
    forever #(PERIOD / 2) remote_clock = !remote_clock;
  end

  // PHY and the remote continue while the controller is in reset
  task apply_reset(int unsigned clocks = RESET_CLOCKS);
    reset <= 1;
    repeat (clocks) @(posedge clock);
    reset <= 0;
  endtask
endinterface
