// Clocks and the reset that a board supplies to one die. The test sets the
// chip clock period before time zero.
interface clock_if;
  localparam real BYPASS_HALF_PS      = 62.5;
  localparam real SLOW_BYPASS_HALF_PS = 625.0;
  localparam real REF_HALF_PS         = 5000.0;
  localparam int  RESET_CYCLES        = 5;

  real  chip_half_ps = 1000.0;

  // Deviation of the reference, the same for both dies, since they share one
  // source
  real  ref_ppm         = 0.0;
  logic clk_chip        = 1'b0;
  logic chip_reset      = 1'b1;
  logic clk_bypass      = 1'b0;
  logic clk_slow_bypass = 1'b0;
  logic clk_ref         = 1'b0;

  // Set if the clock block moves the phase without stopping the clock. Also
  // counts the moves
  bit          steady;
  int unsigned steady_moves;

  // Deviation per cycle is less than one time step, so the time of every
  // edge is accumulated as a real number
  realtime chip_at;
  realtime ref_at;
  always begin
    chip_at += chip_half_ps;
    #(chip_at - $realtime) clk_chip = ~clk_chip;
  end
  always begin
    ref_at += REF_HALF_PS * (1.0 - ref_ppm / 1.0e6);
    #(ref_at - $realtime) clk_ref = ~clk_ref;
  end
  always #(BYPASS_HALF_PS) clk_bypass = ~clk_bypass;
  always #(SLOW_BYPASS_HALF_PS) clk_slow_bypass = ~clk_slow_bypass;

  task automatic apply_reset();
    chip_reset <= 1'b1;
    repeat (RESET_CYCLES) @(posedge clk_chip);
    chip_reset <= 1'b0;
    repeat (RESET_CYCLES) @(posedge clk_chip);
  endtask
endinterface
