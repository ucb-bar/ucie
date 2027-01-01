// Takes a word on every divided clock edge and drives it on the bumps one UI at
// a time, with each clock edge in the middle of its data. Jitter and skew move
// the edges by a random part of the spec's limits at the rate.
`timescale 1ps/100fs
module ideal_sender
  import ideal_phy_pkg::*;
(
  input logic               div_clk,
  input logic [WORD_UI-1:0] words  [SideLaneCount],
  input logic               enable [SideLaneCount],
  output wire                bumps  [SideLaneCount]
);
  import uvm_pkg::*;
  `include "uvm_macros.svh"

  // If a word is longer than at any rate, the clock was stopped before it
  localparam realtime LONGEST_WORD = 12ns;

  // Every edge is delayed by this amount, so that jitter can also move it
  // earlier
  localparam real HEAD_UI = 0.5;
  localparam int  PERCENT = 100;

  typedef struct {
    logic [WORD_UI-1:0] words [SideLaneCount];
    realtime            start;
    realtime            ui;
  } job_t;

  job_t    jobs  [$];
  realtime last_edge;
  int      delay_ui;
  logic    level [SideLaneCount];

  // Fraction of the limits that this run uses, and the skew of its Lanes and
  // its duty cycle within them, from -1 to 1
  real part;
  real skew [SideLaneClkP];
  real duty;

  function automatic real either_way();
    return $urandom_range(2 * PERCENT) / real'(PERCENT) - 1.0;
  endfunction

  always @(posedge div_clk) begin
    if ($realtime - last_edge < LONGEST_WORD) begin
      job_t job;
      job.words = words;
      job.ui    = ($realtime - last_edge) / WORD_UI;
      job.start = $realtime + delay_ui * job.ui;
      jobs.push_back(job);
      `uvm_info("ideal_tx", $sformatf(
        "%m Valid 0x%0h, clock 0x%0h, Lane 0 0x%0h, Lane 1 0x%0h", words[SideLaneValid],
        words[SideLaneClkP], words[0], words[1]), UVM_HIGH)
    end
    last_edge = $realtime;
  end

  initial begin
    automatic ideal_settings settings = new($sformatf("%m"));
    process        sending;
    job_t          job;
    sending = process::self();
    foreach (level[i]) level[i] = 1'b0;
    delay_ui = settings.draw("IDEAL_SEND_DELAY", 0, MAX_SEND_DELAY_UI);
    part = settings.draw("IDEAL_JITTER_PERCENT", 0, SMALL_PERCENT) /
           real'(PERCENT);

    // Edges of the two dies move independently
    sending.srandom(settings.draw("IDEAL_JITTER_SEED", 1, 1 << 30));
    foreach (skew[i]) skew[i] = either_way();
    duty = either_way();
    `uvm_info("ideal_phy", $sformatf(
      "%m sends %0d UI late, with %0.0f %% of the jitter and skew allowed",
      delay_ui, part * PERCENT), UVM_LOW)
    forever begin
      wait (jobs.size() > 0);
      job = jobs.pop_front();
      for (int i = 0; i < WORD_UI; i++) begin
        wait_until(job.start + i * job.ui);
        send_ui(job, i);
      end
    end
  end

  // Every Lane switches at a separate time
  task automatic send_ui(input job_t job, input int i);
    real skew_limit = job.ui > SLOW_UI_PS * 1ps ? SLOW_LANE_SKEW_UI
                                                : LANE_SKEW_UI;
    real shared     = HEAD_UI + part * SHARED_JITTER_UI * either_way();
    real clock      = shared + 0.5 +
                      part * DUTY_ERROR_UI * (i % 2 == 0 ? duty : -duty);
    for (int lane = 0; lane < SideLaneClkP; lane++) begin
      real drive_delay = shared + part * (skew_limit * skew[lane] +
                                 DATA_JITTER_UI * either_way());
      level[lane] <= #(drive_delay * job.ui) job.words[lane][i];
    end
    level[SideLaneClkP] <= #(clock * job.ui) job.words[SideLaneClkP][i];
    level[SideLaneClkN] <= #(clock * job.ui) job.words[SideLaneClkN][i];
  endtask

  task automatic wait_until(realtime moment);
    if (moment > $realtime) #(moment - $realtime);
  endtask

  for (genvar i = 0; i < SideLaneCount; i++) begin : g_bump
    assign bumps[i] = enable[i] ? level[i] : 1'bz;
  end
endmodule
