// Reports of the PHY on its training to the vendor registers, each word as
// software reads it, and the commands of software to the PHY
interface phy_report_if (input logic clock, input logic reset);
  timeunit 1ns;
  timeprecision 1ps;

  import link_registers_pkg::*;

  shown_words_t shown = '0;
  logic job_taken = 0;

  // PHY refuses a job or a command, or loses a result as it has no room for
  // it
  logic refuses = 0;
  logic loses_result = 0;

  // High for one clock for each command
  phy_commands_s commands;
  int unsigned times_given[PHY_COMMANDS] = '{default: 0};

  // Waiting results as software reads them, the oldest first. While
  // plays_results is set, each pop command removes the oldest
  bit plays_results = 0;
  bit [63:0] results[$];
  event results_offered;

  // Planted fault of a PHY that counts two commands without a clock between
  // them as one
  bit merges_pops = 0;
  bit popped_before = 0;
  int unsigned pops_merged = 0;
  wire is_popped = commands.train_pop && !(merges_pops && popped_before);

  logic job_offered;
  phy_choices_s choices;

  always @(posedge clock)
    if (reset === 0)
      for (int unsigned i = 0; i < PHY_COMMANDS; i++)
        times_given[i] <= times_given[i] +
                          32'(i == PhyCommandTrainPop ? is_popped : 1'(commands >> i));
  always @(posedge clock) begin
    popped_before <= commands.train_pop === 1;
    if (commands.train_pop === 1 && !is_popped) pops_merged <= pops_merged + 1;
  end

  always @(negedge clock)
    if (plays_results && is_popped === 1 && results.size() != 0) begin
      void'(results.pop_front());
      show_result();
    end

  function automatic void show_result();
    bit [63:0] oldest = results.size() == 0 ? '0 : results[0];
    oldest[32 + RESULT_WAITS] = results.size() != 0;
    shown[ShownWordResultLow] = oldest[31:0] & SHOWN_BITS[ShownWordResultLow];
    shown[ShownWordResultHigh] = oldest[63:32] & SHOWN_BITS[ShownWordResultHigh];
    shown[ShownWordTrainStatus][RESULT_COUNT +: RESULT_COUNT_BITS] =
        RESULT_COUNT_BITS'(results.size());
  endfunction

  // PHY only accepts commands while software trains the link
  task offer_results(int unsigned count);
    @(negedge clock);
    results.delete();
    repeat (count) results.push_back({$urandom(), $urandom()});
    shown[ShownWordTrainStatus][SOFTWARE_TRAINS] = 1;
    show_result();
    plays_results = 1;
    -> results_offered;
  endtask

  task report_flags(bit is_refused, bit is_lost);
    @(negedge clock);
    refuses = is_refused;
    loses_result = is_lost;
    @(negedge clock);
    refuses = 0;
    loses_result = 0;
  endtask

  task take_job();
    @(negedge clock);
    job_taken = 1;
    @(negedge clock);
    job_taken = 0;
  endtask
endinterface
