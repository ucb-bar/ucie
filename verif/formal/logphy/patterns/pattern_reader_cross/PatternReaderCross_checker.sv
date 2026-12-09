// Checks the pattern reader crossing. The reader is replaced by what
// pattern_reader proves about it, so only the crossing is checked here.

module PatternReaderCross_checker
  import verif_cfg_pkg::*;
(
  input logic clk,
  input logic rx_clk,
  input logic rst,
  input logic ltsm_in_reset,
  input logic req_valid,
  input logic req_ready,
  input logic [1:0] req_type,
  input logic req_aggregate,
  input logic [15:0] req_threshold,
  input logic req_consecutive,
  input logic done,
  input logic resp_valid,
  input logic resp_ready,
  input logic [N_LANES-1:0] resp_lanes,
  input logic resp_aggregate,
  input logic verdict_final,
  input logic [2:0] remote_func_lanes,
  input logic rx_start,
  input logic [1:0] rx_type,
  input logic rx_aggregate_mode,
  input logic [15:0] rx_threshold,
  input logic rx_consecutive,
  input logic rx_done,
  input logic [2:0] rx_func_lanes,
  input logic rx_req_ready,
  input logic rx_resp_valid,
  input logic rx_resp_ready,
  input logic [N_LANES-1:0] rx_lanes,
  input logic rx_aggregate,
  input logic rx_final,
  input logic [N_LANES-1:0] rx_lanes_in,
  input logic rx_aggregate_in,
  input logic rx_word,
  input logic rx_run,
  // Inside the crossing, for the lemmas of the liveness proof only
  input logic aux_arm,
  input logic aux_finished,
  input logic aux_served
);

  default disable iff (rst);

  // ==========================================================================
  // Control side
  // ==========================================================================
  logic fire;
  assign fire = req_valid && req_ready;

  // Windows are numbered, so the reader's start and verdict can be matched
  // to the host window they belong to
  logic [2:0] hc;
  logic h_armed, h_done;
  logic [20:0] h_bits;
  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      hc <= '0;
      h_armed <= 1'b0;
      h_done <= 1'b0;
      h_bits <= '0;
    end else begin
      if (h_armed && (done || ltsm_in_reset)) h_done <= 1'b1;
      if (resp_valid && resp_ready || ltsm_in_reset) h_armed <= 1'b0;
      if (fire) begin
        hc <= hc + 3'd1;
        h_armed <= 1'b1;
        h_done <= 1'b0;
        h_bits <= {req_type, req_aggregate, req_threshold, req_consecutive};
      end
    end

  // ==========================================================================
  // The reader itself, modelled by what pattern_reader proves about it
  // ==========================================================================
  // The reader's outputs are flops, so the _in ports are their next values
  logic win, res, pipe, win_n, res_n;
  assign win_n = rx_start || win && !rx_done;
  assign res_n = !rx_start && (win && rx_done || res && !rx_resp_ready);

  // rid is the window the reader last started. moved and early flag a lane map
  // change or a done ahead of the host.
  logic [2:0] rid;
  logic r_any, moved, early, lap_seen, lap_t;
  always_ff @(posedge rx_clk or posedge rst)
    if (rst) begin
      win <= 1'b0;
      res <= 1'b0;
      pipe <= 1'b0;
      rid <= '0;
      lap_seen <= 1'b0;
      r_any <= 1'b0;
      moved <= 1'b0;
      early <= 1'b0;
    end else begin
      win <= win_n;
      res <= res_n;
      pipe <= !rx_start && win && rx_word && !rx_done;
      if (rx_start) begin
        rid <= hc;
        lap_seen <= lap_t;
        r_any <= 1'b1;
        moved <= 1'b0;
        early <= 1'b0;
      end else begin
        if (win && $changed(rx_func_lanes)) moved <= 1'b1;
        if (win && rx_done && !(rid == hc && h_done)) early <= 1'b1;
      end
    end

  logic [N_LANES:0] rx_verdict, rx_verdict_in;
  assign rx_verdict = {rx_aggregate, rx_lanes};
  assign rx_verdict_in = {rx_aggregate_in, rx_lanes_in};

  // The reader's handshake, as pattern_reader proves it. Stated on its
  // outputs, which the view's flops reset to an idle reader's values.
  PatternReaderEngine_props #(.ENGINE_IS_DUT(1'b0)) u_reader (
    .clk(rx_clk), .rst, .start(rx_start), .done(rx_done),
    .resp_ready(rx_resp_ready), .req_ready(rx_req_ready),
    .resp_valid(rx_resp_valid), .verdict_final(rx_final));
  // Only a start, a word or a lane map change moves the verdict
  // (`assert_pr_settle`). A lane map change can land an edge late.
  assume_rd_settle: assume property (@(posedge rx_clk)
    !rx_start && !(win && rx_word) && !pipe && !$changed(rx_func_lanes) |->
      rx_verdict_in == rx_verdict);

  // ==========================================================================
  // Environment
  // ==========================================================================
  // Counts clk edges since rx_clk last ticked, to bound how slow it runs.
  // With a Sync3 a cycle late each way, the alive round trip is five rx_clk
  // edges and four clk edges, which must fit the 3 x serRatio park timeout.
  // At serRatio 8 that allows three clk edges per rx_clk edge. Silicon has
  // serRatio 32 and rxDivClk at 125 MHz at 4 GT/s, 6.4 control clocks an
  // edge where the timeout allows 18.
  localparam int GAP = 3;
  logic [2:0] rx_edges, rx_seen;
  logic [3:0] gap;
  always_ff @(posedge rx_clk or posedge rst)
    if (rst) rx_edges <= '0;
    else rx_edges <= rx_edges + 3'd1;
  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      rx_seen <= '0;
      gap <= '0;
    end else begin
      rx_seen <= rx_edges;
      gap <= rx_edges != rx_seen ? '0 : gap == 4'hF ? gap : gap + 4'd1;
    end

  // A parked rx_clk has no edges
  assume_pc_parked: assume property (@(posedge rx_clk) rx_run);
  // A running one edges at least every GAP clk edges
  assume_pc_rate: assume property (@(posedge clk) rx_run |-> gap < GAP);

  // The forwarded clock's postamble gives the last word one more edge
  assume_pc_postamble: assume property (@(posedge clk) pipe |-> rx_run);

  // done follows the remote's end of pattern message, so every word is in
  assume_pc_words_before_done: assume property (@(posedge rx_clk)
    h_done |-> !rx_word);

  localparam int MIN_WIN = 32;
  logic [5:0] since_fire;
  always_ff @(posedge clk or posedge rst)
    if (rst) since_fire <= '1;
    else if (fire) since_fire <= '0;
    else if (since_fire != '1) since_fire <= since_fire + 6'd1;
  // Requests come MIN_WIN apart, since each holds a sideband exchange
  assume_pc_window_length: assume property (@(posedge clk)
    fire |-> since_fire >= MIN_WIN);

  // The LTSM holds the lane map while a window is open
  assume_pc_lanes_stable: assume property (@(posedge clk)
    h_armed |-> $stable(remote_func_lanes));

  // The control clock never stops. rx_clk may, which the park timeout covers.
  assume_pc_clk_fair: assume property (s_eventually clk);
  assume_pc_clk_fair_low: assume property (s_eventually !clk);

  // ==========================================================================
  // Assert
  // ==========================================================================
  // hc wraps after eight windows the reader never started, which would make
  // an old start look current, so the lap is flagged until the next start
  logic lapped;
  assign lapped = lap_t != lap_seen;
  always_ff @(posedge clk or posedge rst)
    if (rst) lap_t <= 1'b0;
    else if (fire && hc + 3'd1 == rid && !lapped) lap_t <= !lap_t;

  logic cur;
  assign cur = r_any && rid == hc && !lapped;

  // The reader starts with the request the host took
  assert_pc_start_bits: assert property (@(posedge rx_clk)
    rx_start |-> {rx_type, rx_aggregate_mode, rx_threshold, rx_consecutive}
                 == h_bits);

  // The cycle a verdict goes final
  logic final_q, rise;
  always_ff @(posedge clk or posedge rst)
    if (rst) final_q <= 1'b0;
    else final_q <= verdict_final;
  assign rise = verdict_final && resp_valid && !final_q;
  // At final, the verdict is the reader's, from a run in this window
  assert_pc_verdict: assert property (@(posedge clk)
    rise && cur |-> {resp_aggregate, resp_lanes} == rx_verdict);
  // That run saw a steady lane map and no early done
  assert_pc_verdict_clean: assert property (@(posedge clk)
    rise && cur |-> !moved && !early);
  // That run also had no word left in flight
  assert_pc_verdict_settled: assert property (@(posedge clk)
    rise && cur |-> !win || !pipe);
  // A window the reader never started is a fail
  assert_pc_verdict_unstarted: assert property (@(posedge clk)
    rise && !cur |-> resp_lanes == '0 && !resp_aggregate);
  // The window as the requester sees it. Dropping done after raising it
  // abandons the window, as does a read or an LTSM reset.
  logic h_open;
  always_ff @(posedge clk or posedge rst)
    if (rst) h_open <= 1'b0;
    else if (fire) h_open <= 1'b1;
    else if (resp_valid && resp_ready || ltsm_in_reset || h_done && !done)
      h_open <= 1'b0;

  // A requester that holds done waits on verdict_final, so it always comes,
  // within a bound. A plain liveness assert never converged, and neither did a
  // bound of 64. The lemmas below prove 305, and a cover reaches 48.
  localparam int LIVE_BOUND = 305;
  logic [8:0] waited;
  always_ff @(posedge clk or posedge rst)
    if (rst) waited <= '0;
    else if (h_open && done && !(verdict_final && resp_valid))
      waited <= waited == '1 ? waited : waited + 9'd1;
    else waited <= '0;
  assert_pc_verdict_live: assert property (@(posedge clk)
    waited < LIVE_BOUND);
  cover_pc_wait_long: cover property (@(posedge clk) waited == 9'd48);

  // ==========================================================================
  // Lemmas for the bound. prove.tcl proves them first and then uses them to
  // prove it. They read inside the crossing and the host, so they are proof
  // scaffolding, not part of the interface.

  // With done held, rx_clk cannot stay quiet long, since a quiet rx_clk parks
  // the host and that ends the wait
  logic w, w_q;
  assign w = h_open && done && !(verdict_final && resp_valid);
  logic [5:0] rx_quiet;
  always_ff @(posedge clk or posedge rst)
    if (rst) rx_quiet <= '0;
    else if (rx_edges != rx_seen || !w) rx_quiet <= '0;
    else if (rx_quiet != '1) rx_quiet <= rx_quiet + 6'd1;
  assert_pc_lem_rx_quiet: assert property (@(posedge clk)
    rx_quiet < 6'd36);
  cover_pc_lem_rx_quiet: cover property (@(posedge clk)
    rx_quiet == 6'd28);
  // rx_clk edges in this wait, as rx_tot past its value at the start. It
  // stops 100 past that, so it cannot wrap however fast rx_clk runs. Between
  // waits it runs free, as snap is stale then and an edge on the tick a wait
  // opens must still count.
  logic [7:0] rx_tot, snap;
  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      w_q <= 1'b0;
      snap <= '0;
    end else begin
      w_q <= w;
      if (w && !w_q) snap <= rx_tot;
    end
  always_ff @(posedge rx_clk or posedge rst)
    if (rst) rx_tot <= '0;
    else if (!w_q || 8'(rx_tot - snap) < 8'd100) rx_tot <= rx_tot + 8'd1;
  logic [7:0] rx_n;
  assign rx_n = w_q ? 8'(rx_tot - snap) : '0;
  // E rx_clk edges into a wait, the device has served and finished the
  // current arm
  localparam int E = 8;
  assert_pc_lem_dev_done: assert property (@(posedge clk)
    w && rx_n >= E |-> aux_finished == aux_arm && aux_served == aux_arm);
  cover_pc_lem_dev_6: cover property (@(posedge clk)
    w && rx_n == 8'd6 && aux_finished != aux_arm);
  // From there the host goes final within F clk edges
  localparam int F = 9;
  logic [4:0] post;
  always_ff @(posedge clk or posedge rst)
    if (rst) post <= '0;
    else if (!(w && rx_n >= E)) post <= '0;
    else if (post != '1) post <= post + 5'd1;
  assert_pc_lem_post: assert property (@(posedge clk) post < F);
  cover_pc_lem_post_7: cover property (@(posedge clk) post == 5'd7);
  // Steps on the way, on the host's side of the crossing
  assert_pc_lem_fin_sync: assert property (@(posedge clk)
    post >= 5'd4 |-> host.finishedSync == aux_arm);
  // The flip count matches the served flips seen since the fire
  logic need_s4;
  assign need_s4 = host.started_needTwo ~^ (host.started_flips == 2'd0);
  assert_pc_lem_flips: assert property (@(posedge clk)
    h_armed && host.started_flips != 2'd2 |->
      host.started_servedPrev == (need_s4 ? aux_arm : !aux_arm));
  // Served settled on the arm toggle with rx_clk running means started
  assert_pc_lem_unstuck: assert property (@(posedge clk)
    w && rx_n >= E && !host.rxParked &&
    host.started_servedSync == aux_arm && host.started_servedPrev == aux_arm
    |-> host.started);
  assert_pc_lem_srv_sync: assert property (@(posedge clk)
    post >= 5'd5 |-> host.started_servedSync == aux_arm);
  assert_pc_lem_srv_prev: assert property (@(posedge clk)
    post >= 5'd6 |-> host.started_servedPrev == aux_arm);
  assert_pc_lem_started: assert property (@(posedge clk)
    post >= 5'd6 |-> host.started || host.rxParked);
  // The wait so far, split by stage. Before the device finishes, each rx_clk
  // edge pays for at most 37 clk edges of it. An edge rx_n has counted but
  // rx_quiet has not yet seen is still owed the 36 that rx_quiet is about to
  // drop. After the device finishes, post counts the rest, so the wait stays
  // within 296 and 8. These hold on registers alone and carry no clock, so
  // they hold between clk edges too, where rx_clk edges keep landing.
  logic pend;
  assign pend = w_q && rx_edges != rx_seen;
  assert_pc_lem_cnt_t: assert property (
    w_q && rx_n < E |-> 3'(rx_edges - rx_seen) <= 3'(rx_n));
  assert_pc_lem_quiet_t: assert property (rx_quiet < 6'd36);
  assert_pc_lem_wait_first: assert property (!w_q |-> waited == '0);
  logic [11:0] pre_l, pre_r;
  assign pre_l = 12'(waited) + (pend ? 12'd36 : 12'd0);
  // Times 37 as shifts, as Jasper blackboxes a multiplier
  assign pre_r = (12'(rx_n) << 5) + (12'(rx_n) << 2) + 12'(rx_n) +
    12'(rx_quiet) + 12'd1;
  assert_pc_lem_wait_pre: assert property (
    w_q && rx_n < E |-> pre_l <= pre_r);
  assert_pc_lem_post_t: assert property (post < F);
  assert_pc_lem_wait_post: assert property (
    w_q && rx_n >= E |-> 12'(waited) <= 12'd296 + 12'(post));
  // Once final it holds, even if a parked reader starts late
  assert_pc_verdict_hold: assert property (@(posedge clk)
    verdict_final && final_q |->
      $stable({resp_aggregate, resp_lanes}));

  // What every requester assumes of the host
  PatternReaderHost_props #(.HOST_IS_DUT(1'b1), .N_LANES(N_LANES)) u_host (
    .clk, .rst, .ltsm_in_reset, .req_valid, .req_ready, .done, .resp_valid,
    .resp_ready, .resp_lanes, .resp_aggregate, .verdict_final);

  // ==========================================================================
  // Cover
  // ==========================================================================
  // A verdict goes final after the reader finishes
  cover_pc_reader_final: cover property (@(posedge clk)
    verdict_final && resp_valid && cur && !win && rx_lanes[3]);
  // A verdict goes final through the park timeout
  cover_pc_parked_final: cover property (@(posedge clk)
    verdict_final && resp_valid && cur && win && rx_lanes[3]);
  // A window the reader never started
  cover_pc_unstarted: cover property (@(posedge clk)
    verdict_final && resp_valid && !cur);
  // A second window completes
  cover_pc_second: cover property (@(posedge clk)
    verdict_final && resp_valid && cur && hc == 3'd2);

endmodule

bind PatternReaderCrossView PatternReaderCross_checker u_checker (.*,
  .aux_arm(_host_io_cross_armToggle),
  .aux_finished(_device_io_cross_finished),
  .aux_served(_device_io_cross_served));
