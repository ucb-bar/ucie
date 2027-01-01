// Checks the link state of the Adapter on FDI. It covers the causes of a move,
// the requests to RDI for it, and that every request reaches its state or
// LinkError.

module adapter_state_fv
  import spec_fdi_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic [3:0] rdi_sts,
  input logic [3:0] rdi_req,
  input logic rdi_inband_pres,
  input logic rdi_phyinrecenter,
  input logic rdi_stallreq,
  input logic rdi_stallack,

  // High after a full stall until RDI changes state or accepts a word again
  input logic rdi_leaves,
  input logic rdi_linkerror,
  input logic [3:0] fdi_sts,
  input logic [3:0] fdi_req,
  input logic fdi_phyinrecenter,
  input logic fdi_stallreq,
  input logic fdi_stallack,
  input logic fdi_inband_pres,
  input logic fdi_linkerror,
  input logic fdi_rx_req,
  input logic fdi_rx_sts,
  input logic [3:0] regs_link_state,
  input logic [3:0] regs_rdi_state,
  input logic regs_link_reset,

  // Fatal error is still set in the register block, and a new local error
  input logic error_stands,
  input logic new_error,
  input logic regs_retrain,

  // Valid request of the remote for the state arrives
  input logic rx_req_linkreset,
  input logic rx_req_disable,

  // Request for either state arrives with bad parity
  input logic rx_bad_down,

  // Response to the last request is sent
  input logic answers_down,

  // Local request was sent and the remote hasn't answered it
  input logic request_open,

  // Stall for it arrives, which restarts the time
  input logic request_stalls,

  // Longest wait for an answer, and 0 means no timeout
  input logic [23:0] timeout_cycles,

  // The Adapter reports a timeout of this wait
  input logic timed_out,

  // The Protocol Layer requests Active after a NOP in the same state
  output logic ask_active,

  // Protocol Layer or software has requested Disabled, and LinkReset
  output logic [1:0] ours_down,

  // Only the Protocol Layer has requested them, and FDI hasn't reached the
  // state yet
  output logic [1:0] layer_asks,

  // Link was down and FDI is in Reset again
  output logic link_over
);

  default clocking cb @(posedge clk); endclocking
  logic rst_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) rst_q <= 1'b1;
    else rst_q <= 1'b0;
  end
  default disable iff (rst || rst_q);

  function automatic logic is_up(logic [3:0] rdi_state);
    return is_active(rdi_state) || rdi_state == STS_RETRAIN;
  endfunction
  wire rdi_up = is_up(rdi_sts);
  wire rdi_active = is_active(rdi_sts);
  wire fdi_active = is_active(fdi_sts);
  logic [3:0] rdi_sts_q, fdi_sts_q, rdi_req_q, fdi_req_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {rdi_sts_q, fdi_sts_q, rdi_req_q, fdi_req_q} <= '0;
    end else begin
      {rdi_sts_q, fdi_sts_q, rdi_req_q, fdi_req_q} <=
        {rdi_sts, fdi_sts, rdi_req, fdi_req};
    end
  end
  wire fdi_moves = fdi_sts != fdi_sts_q;

  // Registers show both states without change
  assert_adapter_state_link_state_shown: assert property (regs_link_state == fdi_sts);

  assert_adapter_state_rdi_state_shown: assert property (regs_rdi_state == rdi_sts);

  ///////////////////////////////
  // FDI request qualification //
  ///////////////////////////////
  // In Reset and Retrain a request needs a NOP before it, which is visible for
  // a cycle
  logic nop_shown_q;
  wire nop_shown = nop_shown_q && !fdi_moves;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) nop_shown_q <= 1'b0;
    else nop_shown_q <= nop_shown || fdi_req == REQ_NOP;
  end
  wire down_req_counts = fdi_sts == STS_RESET ? nop_shown : is_up(fdi_sts);
  wire ask_linkreset = fdi_req == REQ_LINKRESET && down_req_counts;
  wire ask_disabled = fdi_req == REQ_DISABLED &&
    (down_req_counts || fdi_sts == STS_LINKRESET);
  assign ask_active = fdi_req == REQ_ACTIVE && nop_shown &&
    fdi_sts inside {STS_RESET, STS_RETRAIN};

  // Each cause of a move is recorded until FDI has reached that state or a
  // higher one. The state of RDI is a cause only until then.
  assign link_over = fdi_sts == STS_RESET && fdi_moves;
  wire comes_to_disabled = fdi_moves && fdi_sts inside {STS_DISABLED,
                                                        STS_LINKERROR};
  wire comes_to_linkreset = fdi_moves && drops_data(fdi_sts);

  // Link reset of the register only clears registers. It is still allowed
  // as a cause here, and assert_adapter_state_linkreset_not_by_register checks
  // without it.
  logic our_linkreset, our_disabled, active_cause;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {our_linkreset, our_disabled} <= '0;
    end else begin
      our_linkreset <= our_linkreset && !comes_to_linkreset ||
        ask_linkreset || !drops_data(fdi_sts) &&
        (regs_link_reset || rdi_sts == STS_LINKRESET);
      our_disabled <= our_disabled && !comes_to_disabled ||
        ask_disabled || !(fdi_sts inside {STS_DISABLED, STS_LINKERROR}) &&
        rdi_sts == STS_DISABLED;
    end
  end

  // Valid requests of the Protocol Layer, LinkReset in bit 0 and Disabled in
  // bit 1, until FDI is in the state or a higher one
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      layer_asks <= '0;
    end else begin
      layer_asks <= {ask_disabled, ask_linkreset} |
        layer_asks & ~{comes_to_disabled, comes_to_linkreset};
    end
  end

  // Requests of the remote, LinkReset in bit 0 and Disabled in bit 1, based
  // only on the pins. "Remote Link partner requests entry" has no exception. A
  // request that arrived while a Link was present is therefore due until FDI is
  // in the state or a higher one, however that Link ends and however long the
  // handshakes of FDI take. Only with RDI in Reset and no Link a message
  // requests nothing, and rx_req_linkreset and rx_req_disable exclude that
  // case.
  // - Request is live until its response is sent. The remote goes down with
  //   the response, and FDI has to follow if it isn't in the state by then.
  // - If the Link ends before that, through a down state of RDI or a failed
  //   training, no response is expected. FDI enters the state once, or does
  //   nothing if it was in it since the Link ended. The Reset after a down
  //   state belongs to that state, and a new down state restarts the count.
  wire rdi_down = rdi_sts inside {STS_LINKRESET, STS_DISABLED, STS_LINKERROR};
  wire link_there = rdi_inband_pres || rdi_phyinrecenter;
  wire no_link = rdi_sts == STS_RESET && !link_there;
  wire link_ended = rdi_down || no_link;
  wire at_linkreset = fdi_sts inside {STS_LINKRESET, STS_DISABLED,
                                      STS_LINKERROR};
  wire at_disabled = fdi_sts inside {STS_DISABLED, STS_LINKERROR};
  wire [1:0] at_state = {at_disabled, at_linkreset};
  wire [1:0] they_ask = {rx_req_disable, rx_req_linkreset};
  logic last_is_disabled, rdi_down_q;
  wire [1:0] answered = {2{answers_down}} &
    {last_is_disabled, !last_is_disabled};
  logic [1:0] live, ended, follow_due, been_there_q;
  wire [1:0] been_there = been_there_q & {2{!rdi_down || rdi_down_q}};
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {last_is_disabled, rdi_down_q} <= '0;
      {live, ended, follow_due, been_there_q} <= '0;
    end else begin
      if (they_ask != '0) last_is_disabled <= rx_req_disable;
      rdi_down_q <= rdi_down;
      been_there_q <= {2{link_ended}} & (been_there | at_state);
      live <= {2{!link_ended}} & (they_ask | live & ~answered);
      ended <= ~at_state & (ended |
        {2{link_ended}} & (they_ask | live) & ~been_there);
      follow_due <= ~at_state & (follow_due | answered);
    end
  end
  wire [1:0] owed = live | ended | follow_due;

  // One request is a cause for FDI to go down once. LinkReset and the Reset
  // after it don't replace a Disabled. FDI may enter the state a second time
  // only if it leaves it while the request is still live.
  //
  // Inside the Adapter the request is live a little longer than on the pins.
  // The last word of the response takes PIN_DELAY clocks from the pins back to
  // the link manager, and a flop records that it was sent. These signals only
  // define when a move is allowed.
  localparam int HEARS = verif_cfg_pkg::PIN_DELAY + 1;
  logic [1:0] theirs;
  logic [HEARS-1:0][1:0] answered_ago;
  logic [1:0] live_inside;
  always_comb begin
    live_inside = live;
    foreach (answered_ago[i]) live_inside |= answered_ago[i];
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {theirs, answered_ago} <= '0;
    end else begin
      answered_ago <= {answered_ago[HEARS-2:0], answered};
      theirs <= they_ask & ~({2{link_ended}} & (been_there | at_state)) |
        theirs & ~at_state | {2{link_over}} & live_inside;
    end
  end
  assign ours_down = {our_disabled, our_linkreset};

  // Move that no longer waits for the remote is its own cause
  wire [1:0] has_to_go = ended | follow_due;
  wire linkreset_asked = our_linkreset || theirs[0] || has_to_go[0];
  wire disabled_asked = our_disabled || theirs[1] || has_to_go[1];

  // FDI has to show the state that RDI entered even if RDI has left it since
  logic linkreset_to_show, disabled_to_show;
  wire linkreset_cause = linkreset_asked || linkreset_to_show;
  wire disabled_cause = disabled_asked || disabled_to_show;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) active_cause <= 1'b0;
    else active_cause <= ask_active || active_cause && !fdi_moves;
  end

  assert_adapter_state_linkreset_cause: assert property (
      fdi_moves && fdi_sts == STS_LINKRESET |-> linkreset_cause
  );

  assert_adapter_state_disabled_cause: assert property (
      fdi_moves && fdi_sts == STS_DISABLED |-> disabled_cause
  );

  cover_adapter_state_linkreset_only_to_show: cover property (
      fdi_moves && fdi_sts == STS_LINKRESET && !linkreset_asked &&
        linkreset_to_show
  );

  cover_adapter_state_disabled_only_to_show: cover property (
      fdi_moves && fdi_sts == STS_DISABLED && !disabled_asked &&
        disabled_to_show
  );

  assert_adapter_state_active_cause: assert property (
      fdi_moves && fdi_sts == STS_ACTIVE && fdi_sts_q != STS_PMNAK |->
        active_cause
  );

  // RDI enters LinkError first, whatever the cause
  assert_adapter_state_linkerror_after_rdi: assert property (
      fdi_moves && fdi_sts == STS_LINKERROR |-> rdi_sts_q == STS_LINKERROR
  );

  // Link that trains or is present in Reset will reach the remote. FDI
  // therefore doesn't go down alone on a request there, and both sides agree
  // once RDI is up.
  //
  // FDI still shows a state that RDI had before Reset, and LinkReset doesn't
  // replace a Disabled. If the remote has requested the state, FDI isn't alone
  // in it, whatever the state of RDI. A request from the previous Link can
  // still take FDI down, but only to that same state.
  logic rdi_down_owed, rdi_disabled_owed;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {rdi_down_owed, rdi_disabled_owed} <= '0;
    end else begin
      rdi_down_owed <= !drops_data(fdi_sts) &&
        (rdi_down_owed || rdi_down && rdi_sts != rdi_sts_q);
      rdi_disabled_owed <= !(fdi_sts inside {STS_DISABLED, STS_LINKERROR}) &&
        (rdi_disabled_owed || rdi_sts == STS_DISABLED && rdi_sts_q != rdi_sts);
    end
  end
  wire link_coming = rdi_sts == STS_RESET && fdi_sts == STS_RESET &&
    !rdi_down_owed && !rdi_disabled_owed &&
    (rdi_phyinrecenter || rdi_inband_pres);

  // RDI can have been in LinkReset or Disabled and be back in Reset before FDI
  // could show it, for instance if FDI leaves LinkError later than RDI. FDI may
  // still show that state while a new Link trains.
  //
  // RDI entered the state "when requested by remote Link partner through the
  // relevant sideband message", or only the PHY took it there, and the Adapter
  // may enter on "an implementation specific internal condition". FDI shows the
  // state once, and only that state. A request of the Protocol Layer alone
  // still waits.
  //
  // FDI that has been in LinkError since before the last Reset of RDI shows
  // none of the later states of RDI
  logic error_is_old_q;
  wire error_is_old = fdi_sts == STS_LINKERROR &&
    (rdi_sts == STS_RESET || error_is_old_q && !fdi_moves);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) error_is_old_q <= 1'b0;
    else error_is_old_q <= error_is_old;
  end
  wire error_counts = fdi_sts == STS_LINKERROR && !error_is_old;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {linkreset_to_show, disabled_to_show} <= '0;
    end else begin
      linkreset_to_show <= rdi_sts != STS_LINKERROR && !error_counts &&
        !(fdi_sts inside {STS_LINKRESET, STS_DISABLED}) &&
        (linkreset_to_show ||
          rdi_sts == STS_LINKRESET && rdi_sts_q != rdi_sts);
      disabled_to_show <= rdi_sts != STS_LINKERROR && !error_counts &&
        fdi_sts != STS_DISABLED &&
        (disabled_to_show || rdi_sts == STS_DISABLED && rdi_sts_q != rdi_sts);
    end
  end
  wire link_starts = rdi_sts == STS_RESET && fdi_sts == STS_RESET &&
    (rdi_phyinrecenter || rdi_inband_pres);

  // LinkReset that still has to be shown takes FDI down in any case.
  // "Disabled transition takes priority over LinkReset transition", so FDI goes
  // to Disabled at once if that was requested.
  logic [1:0] asked_down;
  wire asked_over_linkreset = linkreset_to_show && asked_down[1];

  assert_adapter_state_down_not_alone: assert property (
      link_starts [*3] ##1 rdi_sts != STS_LINKERROR |->
        (fdi_sts != STS_LINKRESET || theirs[0] || has_to_go[0] ||
          linkreset_to_show) &&
        (fdi_sts != STS_DISABLED || theirs[1] || has_to_go[1] ||
          disabled_to_show || asked_over_linkreset)
  );

  cover_adapter_state_disabled_over_linkreset: cover property (
      link_starts [*3] ##1 fdi_sts == STS_DISABLED && asked_over_linkreset &&
        !theirs[1] && !has_to_go[1] && !disabled_to_show
  );

  cover_adapter_state_linkreset_shown_late: cover property (
      link_starts [*3] ##1 fdi_sts == STS_LINKRESET && linkreset_to_show
  );

  cover_adapter_state_disabled_shown_late: cover property (
      link_starts [*3] ##1 fdi_sts == STS_DISABLED && disabled_to_show
  );

  // Whatever the state of RDI, one entry of RDI takes FDI down once. A second
  // entry needs a new request.
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      asked_down <= '0;
    end else begin
      asked_down[0] <= asked_down[0] && !comes_to_linkreset ||
        ask_linkreset || !drops_data(fdi_sts) && regs_link_reset;
      asked_down[1] <= asked_down[1] && !comes_to_disabled || ask_disabled;
    end
  end
  wire [1:0] has_reason = asked_down | theirs | has_to_go;

  assert_adapter_state_shown_once: assert property (
      fdi_moves |->
        (fdi_sts != STS_LINKRESET || has_reason[0] || linkreset_to_show) &&
        (fdi_sts != STS_DISABLED || has_reason[1] || disabled_to_show)
  );

  // Register isn't a cause for LinkReset. The first rule uses the same
  // causes as assert_adapter_state_linkreset_cause, and the second one checks
  // each entry separately.
  logic linkreset_wanted;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      linkreset_wanted <= 1'b0;
    end else begin
      linkreset_wanted <= linkreset_wanted && !comes_to_linkreset ||
        ask_linkreset || !drops_data(fdi_sts) && rdi_sts == STS_LINKRESET;
    end
  end

  assert_adapter_state_linkreset_not_by_register: assert property (
      fdi_moves && fdi_sts == STS_LINKRESET |->
        linkreset_wanted || theirs[0] || has_to_go[0] || linkreset_to_show
  );

  assert_adapter_state_linkreset_again_not_by_register: assert property (
      fdi_moves && fdi_sts == STS_LINKRESET |->
        layer_asks[0] || theirs[0] || has_to_go[0] || linkreset_to_show
  );

  cover_adapter_state_linkreset_after_register: cover property (
      regs_link_reset && !drops_data(fdi_sts) ##[1:$]
        fdi_moves && fdi_sts == STS_LINKRESET
  );

  // If RDI goes down while FDI is in LinkError, the local Adapter hasn't
  // requested it during the previous state of RDI
  logic rdi_asked_down_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      rdi_asked_down_q <= 1'b0;
    end else begin
      rdi_asked_down_q <= rdi_req inside {REQ_LINKRESET, REQ_DISABLED} ||
        rdi_asked_down_q && rdi_sts == rdi_sts_q;
    end
  end

  assert_adapter_state_error_down_not_local: assert property (
      rdi_sts inside {STS_LINKRESET, STS_DISABLED} && rdi_sts != rdi_sts_q &&
      fdi_sts_q == STS_LINKERROR |-> !rdi_asked_down_q
  );

  cover_adapter_state_error_down_not_local: cover property (
      rdi_sts inside {STS_LINKRESET, STS_DISABLED} && rdi_sts != rdi_sts_q &&
      fdi_sts_q == STS_LINKERROR
  );

  cover_adapter_state_remote_disabled_coming: cover property (
      link_coming [*3] ##1 rdi_sts == STS_RESET &&
        fdi_sts == STS_DISABLED && !our_disabled
  );

  // LinkReset never needs this exception with a PHY that keeps 40 quiet clocks
  // before each Link, so it has no cover. The down state of RDI serves an old
  // request, and a request from a failed training is served in those clocks.
  // The spec doesn't require this rule. It depends on
  // assume_d2d_adapter_stale_requests_over.
  assert_adapter_state_no_linkreset_while_coming: assert property (
      link_starts [*3] ##1 rdi_sts != STS_LINKERROR |->
        fdi_sts != STS_LINKRESET || linkreset_to_show
  );

  cover_adapter_state_linkreset_waits: cover property (
      link_coming [*3] ##0 ask_linkreset ##[1:$] fdi_moves &&
        fdi_sts == STS_LINKRESET && rdi_up
  );

  cover_adapter_state_disabled_waits: cover property (
      link_coming [*3] ##0 ask_disabled ##[1:$] fdi_moves &&
        fdi_sts == STS_DISABLED && rdi_up
  );

  // FDI can still be up after the Link has ended and RDI is up again. FDI may
  // then only go to the down state that RDI had, or to a state of a higher
  // priority.
  function automatic logic [1:0] rank(logic [3:0] rdi_state);
    case (rdi_state)
      STS_LINKRESET: return 2'd1;
      STS_DISABLED: return 2'd2;
      STS_LINKERROR: return 2'd3;
      default: return 2'd0;
    endcase
  endfunction
  logic left_behind, linkreset_open;
  logic [1:0] ended_in;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {left_behind, linkreset_open, ended_in} <= '0;
    end else begin
      left_behind <= fdi_active && (left_behind || !rdi_up);
      if (!left_behind) ended_in <= rank(rdi_sts);

      // State that only has to be shown is no reason for LinkReset if RDI
      // ended in Disabled
      if (!left_behind) linkreset_open <= linkreset_asked;
    end
  end

  assert_adapter_state_behind_goes_down: assert property (
      fdi_moves && !fdi_active && $past(left_behind) |->
        drops_data(fdi_sts) && rank(fdi_sts) >= $past(ended_in) ||
        fdi_sts == STS_LINKRESET && $past(linkreset_open)
  );

  // "If RDI moves to a state that is of a higher priority order than the
  // current Adapter LSM, it is required for the Adapter to propagate that". FDI
  // can already be leaving LinkReset, so it may pass through Reset. The rule
  // also holds if RDI has moved on in the meantime. The time limit is a choice
  // of this checker.
  localparam int HIGHER_WITHIN = 4;
  localparam int HIGHER_WIDTH = $clog2(HIGHER_WITHIN + 1);
  logic [1:0] higher_q;
  logic [HIGHER_WIDTH-1:0] higher_for;

  // "Once lp_stallack de-asserts, the state transition is considered complete",
  // so the next move can't start while the Protocol Layer still holds it high.
  // That time doesn't count for the Adapter. LinkError doesn't wait for this.
  wire protocol_holds = !fdi_stallreq && fdi_stallack &&
    rdi_sts != STS_LINKERROR && higher_q != rank(STS_LINKERROR);

  // FDI has shown this state of RDI once, and may have left it since
  logic ranked_q;
  wire ranked = ranked_q && rdi_sts == rdi_sts_q ||
    rank(fdi_sts) >= rank(rdi_sts) && !error_is_old;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) ranked_q <= 1'b0;
    else ranked_q <= ranked;
  end
  wire higher_new = rank(rdi_sts) > rank(STS_LINKRESET) && !ranked &&
    rank(rdi_sts) > higher_q && (higher_q != '0 || fdi_sts == STS_LINKRESET);
  wire [1:0] higher = higher_new ? rank(rdi_sts) : higher_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {higher_q, higher_for} <= '0;
    end else begin
      higher_q <= rank(fdi_sts) >= higher ? '0 : higher;
      if (higher_new) higher_for <= HIGHER_WIDTH'(1);
      else if (!protocol_holds && higher_for != HIGHER_WIDTH'(HIGHER_WITHIN)) begin
        higher_for <= higher_for + 1'b1;
      end
    end
  end

  assert_adapter_state_higher_in_time: assert property (
      higher_q != '0 && higher_for == HIGHER_WIDTH'(HIGHER_WITHIN) |->
        rank(fdi_sts) >= higher_q
  );

  assert_adapter_state_higher_way: assert property (
      higher_q != '0 |-> fdi_sts == STS_RESET || rank(fdi_sts) != '0
  );

  cover_adapter_state_higher_after_wait: cover property (
      higher_q != '0 && protocol_holds ##[1:$]
        higher_q != '0 && rank(fdi_sts) >= higher_q
  );

  cover_adapter_state_higher_by_reset: cover property (
      higher_q != '0 && fdi_sts == STS_RESET ##1
        rank(fdi_sts) >= $past(higher_q)
  );

  cover_adapter_state_behind_both: cover property (
      $past(left_behind) && fdi_moves && fdi_sts == STS_LINKRESET &&
        $past(ended_in) == rank(STS_DISABLED) ##1
      fdi_sts == STS_LINKRESET [*0:$] ##1 fdi_sts == STS_DISABLED
  );

  // FDI in Retrain doesn't return to Active for a Link that has ended either
  assert_adapter_state_no_active_when_down: assert property (
      fdi_moves && fdi_sts == STS_ACTIVE && fdi_sts_q != STS_PMNAK |->
        !rdi_down_owed
  );

  cover_adapter_state_behind_to_linkreset: cover property (
      $past(left_behind && rdi_up) && fdi_moves &&
        fdi_sts == STS_LINKRESET
  );

  cover_adapter_state_behind_to_disabled: cover property (
      $past(left_behind && rdi_up) && fdi_moves &&
        fdi_sts == STS_DISABLED
  );

  /////////////
  // Retrain //
  /////////////
  // RDI has been in Retrain since FDI last entered Active
  logic retrain_owed;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      retrain_owed <= 1'b0;
    end else begin
      retrain_owed <= fdi_active &&
        (retrain_owed || rdi_sts == STS_RETRAIN);
    end
  end

  assert_adapter_state_retrain_after_rdi: assert property (
      fdi_moves && fdi_sts == STS_RETRAIN |-> retrain_owed
  );

  assert_adapter_state_retrain_follows: assert property (
      retrain_owed && fdi_active |-> s_eventually !fdi_active
  );

  // PHY can end its stall before RDI changes state, so a full stall means
  // that a change may follow. FDI then stays out of Active, or is stalled
  // itself until it follows or the PHY has continued.
  //
  // Spec doesn't have this rule. It excludes an FDI that is still up from a
  // Link that has ended. RDI can return before the Protocol Layer lets FDI
  // leave, and the Retrain of the new Link doesn't concern FDI.
  assert_adapter_state_retrain_stalled: assert property (
      rdi_sts == STS_RETRAIN && fdi_active && !left_behind |->
        fdi_stallreq && fdi_stallack
  );

  cover_adapter_state_retrain_behind: cover property (
      rdi_sts == STS_RETRAIN && fdi_active && left_behind &&
        !(fdi_stallreq && fdi_stallack)
  );

  assert_adapter_state_no_active_after_stall: assert property (
      fdi_moves && fdi_sts == STS_ACTIVE && fdi_sts_q != STS_PMNAK |->
        !rdi_leaves
  );

  cover_adapter_state_stall_ends_first: cover property (
      rdi_leaves && !rdi_stallreq && !rdi_stallack ##1 rdi_sts == STS_RETRAIN
  );

  // RDI is requested to leave Retrain only once FDI is in Retrain
  assert_adapter_state_retrain_exit_waits: assert property (
      rdi_sts == STS_RETRAIN && rdi_sts_q == STS_RETRAIN &&
      rdi_req == REQ_ACTIVE && rdi_req_q != REQ_ACTIVE |-> !fdi_active
  );

  assert_adapter_state_retrain_exit_requested: assert property (
      rdi_sts == STS_RETRAIN |->
        s_eventually (rdi_req == REQ_ACTIVE && rdi_req_q == REQ_NOP ||
                      rdi_sts != STS_RETRAIN)
  );

  // Protocol Layer or software requests a Retrain from RDI, both only with
  // the Link up. Setting the software bit once starts one Retrain.
  wire retrain_asked = fdi_active && rdi_active &&
    (fdi_req == REQ_RETRAIN || regs_retrain);
  logic retrain_cause;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) retrain_cause <= 1'b0;
    else retrain_cause <= rdi_active && (retrain_cause || retrain_asked);
  end

  assert_adapter_state_retrain_cause: assert property (
      rdi_req == REQ_RETRAIN && rdi_req_q != REQ_RETRAIN |->
        retrain_cause || retrain_asked
  );

  // Retrain needs a Link that is up. The Link ends as RDI goes down, and
  // lasts again from the time FDI turns Active for the next one. RDI can pass
  // through Active before that, with FDI still up from the old Link.
  logic link_gone;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      link_gone <= 1'b1;
    end else begin
      link_gone <= rdi_down ||
        link_gone && !(fdi_moves && fdi_active && fdi_sts_q == STS_RESET);
    end
  end

  assert_adapter_state_retrain_new_link: assert property (
      link_gone && (is_up(rdi_sts) || rdi_req_q != REQ_RETRAIN) |->
        rdi_req != REQ_RETRAIN
  );

  cover_adapter_state_retrain_link_gone: cover property (
      fdi_active throughout (rdi_active && fdi_req == REQ_RETRAIN ##[1:$]
        fdi_req != REQ_RETRAIN && rdi_sts == STS_LINKRESET ##[1:$]
        link_gone && rdi_active)
  );

  assert_adapter_state_retrain_happens: assert property (
      retrain_asked |-> s_eventually !fdi_active
  );

  cover_adapter_state_retrain_by_software: cover property (
      regs_retrain && fdi_active && fdi_req == REQ_ACTIVE ##[1:$]
        fdi_sts == STS_RETRAIN
  );

  ////////////////////////////
  // LinkReset and Disabled //
  ////////////////////////////
  // RDI is requested to enter the state only once FDI is in it
  assert_adapter_state_linkreset_passed_on: assert property (
      rdi_req == REQ_LINKRESET && rdi_req_q != REQ_LINKRESET |->
        STS_LINKRESET inside {fdi_sts, fdi_sts_q}
  );

  assert_adapter_state_disabled_passed_on: assert property (
      rdi_req == REQ_DISABLED && rdi_req_q != REQ_DISABLED |->
        STS_DISABLED inside {fdi_sts, fdi_sts_q}
  );

  // RDI is then requested to enter it from any state, including a Reset before
  // the first training. Only an RDI that has shown the state since it was last
  // up and returned to Reset without a request isn't requested again. The limit
  // is a choice of this checker.
  localparam int ASKED_WITHIN = 4;
  logic rdi_was_linkreset, rdi_was_disabled;
  wire rdi_been_linkreset = rdi_was_linkreset || rdi_sts == STS_LINKRESET;
  wire rdi_been_disabled = rdi_was_disabled || rdi_sts == STS_DISABLED;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {rdi_was_linkreset, rdi_was_disabled} <= '0;
    end else begin
      {rdi_was_linkreset, rdi_was_disabled} <=
        rdi_up ? '0 : {rdi_been_linkreset, rdi_been_disabled};
    end
  end

  // In that time FDI can go from LinkReset to Disabled
  wire linkreset_unasked = fdi_sts == STS_LINKRESET && !rdi_been_linkreset &&
    !(rdi_req inside {REQ_LINKRESET, REQ_DISABLED}) && !drops_data(rdi_sts);
  wire disabled_unasked = fdi_sts == STS_DISABLED && !rdi_been_disabled &&
    rdi_req != REQ_DISABLED && !(rdi_sts inside {STS_DISABLED, STS_LINKERROR});

  assert_adapter_state_linkreset_reaches_rdi: assert property (
      linkreset_unasked |-> ##[0:ASKED_WITHIN - 1] !linkreset_unasked
  );

  assert_adapter_state_disabled_reaches_rdi: assert property (
      disabled_unasked |-> ##[0:ASKED_WITHIN - 1] !disabled_unasked
  );

  // Request also stays until RDI has shown the state, except for the NOP
  // that Reset requires. Otherwise RDI could go to Reset and back forever and
  // never sample it. The reaction to a new state comes a clock later.
  wire rdi_stays = rdi_sts == rdi_sts_q;
  wire in_reset_or_error = rdi_sts inside {STS_RESET, STS_LINKERROR};

  assert_adapter_state_linkreset_kept: assert property (
      rdi_req_q == REQ_LINKRESET && !rdi_been_linkreset && !rdi_been_disabled &&
      rdi_stays && !in_reset_or_error |->
        rdi_req inside {REQ_LINKRESET, REQ_DISABLED}
  );

  assert_adapter_state_disabled_kept: assert property (
      rdi_req_q == REQ_DISABLED && !rdi_been_disabled && rdi_stays &&
      !in_reset_or_error |-> rdi_req == REQ_DISABLED
  );

  // RDI goes from LinkReset to Disabled "based on observing lp_state_req ==
  // Disabled", and an Active request there would take it to Reset instead
  assert_adapter_state_disabled_in_linkreset: assert property (
      fdi_sts == STS_DISABLED && fdi_sts_q == STS_DISABLED &&
      !rdi_been_disabled && rdi_sts == STS_LINKRESET && rdi_stays |->
        rdi_req == REQ_DISABLED
  );

  // Request for a higher state isn't replaced by one for a lower state
  assert_adapter_state_disabled_not_lowered: assert property (
      rdi_req_q == REQ_DISABLED |-> rdi_req != REQ_LINKRESET
  );

  // Request reaches its state or a higher one. Only the remote can block it
  // forever, by not answering a local request or by not going down after the
  // response to its own. The first rule of each pair checks this for any
  // timeout setting. The second one checks that the timeout ends such a wait.
  // With the timeout off, or with one Stall after the other, nothing ends it.
  wire remote_owes = request_open || follow_due != '0 && rdi_active;
  wire time_runs = timeout_cycles != '0 && !request_stalls;

  assert_adapter_state_linkreset_reached: assert property (ask_linkreset |->
    s_eventually (at_linkreset or (always remote_owes)));

  assert_adapter_state_linkreset_in_time: assert property (ask_linkreset |->
    (s_eventually at_linkreset) or (always s_eventually !time_runs));

  assert_adapter_state_disabled_reached: assert property (ask_disabled |->
    s_eventually (at_disabled or (always remote_owes)));

  assert_adapter_state_disabled_in_time: assert property (ask_disabled |->
    (s_eventually at_disabled) or (always s_eventually !time_runs));

  // Timeout alone takes FDI there while the remote doesn't answer
  cover_adapter_state_linkreset_by_timeout: cover property (
      (ask_linkreset && !at_linkreset && remote_owes && !rdi_linkerror) [*4]
      ##0 timed_out ##[1:$] at_linkreset
  );

  cover_adapter_state_disabled_by_timeout: cover property (
      (ask_disabled && !at_disabled && remote_owes && !rdi_linkerror) [*4]
      ##0 timed_out ##[1:$] at_disabled
  );

  // FDI goes from LinkReset to Disabled once either side has requested it,
  // "based on observing lp_state_req == Disabled". A later Active request
  // doesn't cancel this, whether the local request to the remote was already
  // sent or is held back.
  wire fdi_settled = !fdi_rx_req && !fdi_rx_sts && !fdi_stallreq &&
    !fdi_stallack && !fdi_linkerror;
  logic disabled_due;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) disabled_due <= 1'b0;
    else disabled_due <= ask_disabled || disabled_due && !at_disabled;
  end
  wire leaves_to_reset = fdi_moves && fdi_sts == STS_RESET &&
    fdi_sts_q == STS_LINKRESET;

  assert_adapter_state_disabled_not_lost: assert property (
      leaves_to_reset |-> !disabled_due
  );

  cover_adapter_state_disabled_after_active: cover property (
      (fdi_sts == STS_LINKRESET throughout
        (ask_disabled ##[1:$] fdi_req == REQ_ACTIVE [*2])) ##1 at_disabled
  );

  // In LinkReset a request for Disabled can wait for an old Active request that
  // isn't answered there. RDI ends that wait, as it follows to LinkReset or
  // goes to LinkError after 8 ms. No Link is left then and no remote can
  // receive a request, so FDI enters Disabled alone. The limit is a choice of
  // this checker, and the handshakes of FDI can take their time first.
  localparam int ALONE_WITHIN = 4;
  wire nobody_there = drops_data(rdi_sts) ||
    rdi_sts == STS_RESET && !rdi_inband_pres && !rdi_phyinrecenter;
  wire disabled_waits = fdi_sts == STS_LINKRESET &&
    (ask_disabled || disabled_due) && nobody_there && fdi_settled;

  assert_adapter_state_disabled_alone: assert property (
      disabled_waits |-> ##[0:ALONE_WITHIN - 1] !disabled_waits
  );

  cover_adapter_state_disabled_alone: cover property (
      fdi_sts == STS_LINKRESET && ask_disabled throughout
        (rdi_up ##[1:$] disabled_waits)
  );

  // State that FDI owes the remote, based on the record above
  assert_adapter_state_remote_linkreset_reached: assert property (
      owed[0] |-> s_eventually (at_linkreset || !owed[0])
  );

  // While its Link trains, FDI may go through Reset on an Active request
  assert_adapter_state_remote_disabled_reached: assert property (
      owed[1] |-> s_eventually (at_disabled || !owed[1])
  );

  // No response is expected once the Link has ended, so FDI enters the state as
  // soon as its handshakes are over. An FDI that stays in LinkReset can hold
  // RDI in Reset, where no response can be sent. FDI therefore goes to Disabled
  // first there, and the response follows if RDI comes up. The limit is a
  // choice of this checker.
  localparam int THEIRS_WITHIN = 12;
  wire their_linkreset_waits = ended[0] && fdi_sts == STS_RESET &&
    fdi_settled;
  wire their_disabled_waits = fdi_settled &&
    (ended[1] && fdi_sts inside {STS_RESET, STS_LINKRESET} ||
     live[1] && fdi_sts == STS_LINKRESET && rdi_sts == STS_RESET);

  assert_adapter_state_remote_linkreset_alone: assert property (
      their_linkreset_waits |-> ##[0:THEIRS_WITHIN - 1] !their_linkreset_waits
  );

  assert_adapter_state_remote_disabled_alone: assert property (
      their_disabled_waits |-> ##[0:THEIRS_WITHIN - 1] !their_disabled_waits
  );

  cover_adapter_state_remote_disabled_alone: cover property (
      fdi_sts == STS_LINKRESET && rdi_sts == STS_LINKRESET && rx_req_disable
        ##[1:THEIRS_WITHIN] fdi_sts == STS_DISABLED
  );

  cover_adapter_state_remote_disabled_in_reset: cover property (
      fdi_sts == STS_RESET && rdi_sts == STS_LINKRESET && rx_req_disable
        ##[1:THEIRS_WITHIN] fdi_sts == STS_DISABLED
  );

  // RDI can go down a second time without a Link in between. What FDI showed in
  // the first down state doesn't count for the second, so a request of the
  // remote is due again.
  logic was_down_q, down_again_q;
  wire down_again = rdi_down &&
    (down_again_q || was_down_q && !rdi_down_q);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {was_down_q, down_again_q} <= '0;
    end else begin
      was_down_q <= link_ended && (was_down_q || rdi_down);
      down_again_q <= down_again;
    end
  end
  wire [1:0] asks_down_again = they_ask & ~been_there & ~at_state &
    {2{down_again}};

  cover_adapter_state_remote_linkreset_down_again: cover property (asks_down_again[0]);

  cover_adapter_state_remote_disabled_down_again: cover property (asks_down_again[1]);

  // Protocol Layer holds FDI, and the next Link is present first
  cover_adapter_state_remote_disabled_next_link: cover property (
      ended[1] && fdi_sts != STS_DISABLED && link_there ##[1:$]
        fdi_sts == STS_DISABLED
  );

  // If FDI isn't in the state when the response is sent, it follows. This
  // includes a move out of Reset, and an RDI that was down and is up again by
  // then.
  wire follow_waits = follow_due != '0 && fdi_sts == STS_RESET && fdi_settled;

  assert_adapter_state_answer_followed: assert property (
      follow_waits |-> ##[0:THEIRS_WITHIN - 1] !follow_waits
  );

  cover_adapter_state_answer_followed: cover property (
      follow_waits && follow_due[1] ##[1:THEIRS_WITHIN] at_disabled
  );

  cover_adapter_state_answer_followed_again: cover property (
      live[1] && link_over ##[1:$] follow_waits ##[1:$] follow_due == '0
  );

  cover_adapter_state_remote_disabled_failed_training: cover property (
      live[1] && fdi_sts == STS_RESET && no_link ##[1:$]
        fdi_sts == STS_DISABLED
  );

  cover_adapter_state_remote_disabled_before_answer: cover property (
      live[1] && fdi_sts == STS_LINKRESET && rdi_sts == STS_RESET ##[1:$]
        fdi_sts == STS_DISABLED && live[1] ##[1:$] answered[1]
  );

  // RDI can enter the state first, and then no request is needed. FDI has to
  // show that state or a higher one once.
  wire shows_error = fdi_sts == STS_LINKERROR && !error_is_old;
  logic shown_q;
  wire shows_it = shows_error || fdi_sts == STS_DISABLED ||
    fdi_sts == STS_LINKRESET && rdi_sts != STS_DISABLED;
  wire shown = shows_it || shown_q && rdi_sts == rdi_sts_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) shown_q <= 1'b0;
    else shown_q <= shown;
  end

  assert_adapter_state_follows_rdi_linkreset: assert property (
      rdi_sts == STS_LINKRESET && !shown |-> s_eventually at_linkreset
  );

  assert_adapter_state_follows_rdi_disabled: assert property (
      rdi_sts == STS_DISABLED && !shown |-> s_eventually at_disabled
  );

  // In Reset nothing blocks FDI once its handshakes are over. The limit is a
  // choice of this checker.
  wire rdi_state_waits = rdi_sts inside {STS_LINKRESET, STS_DISABLED} &&
    !shown && fdi_sts == STS_RESET && fdi_settled;

  assert_adapter_state_rdi_state_followed: assert property (
      rdi_state_waits |-> ##[0:THEIRS_WITHIN - 1] !rdi_state_waits
  );
  for (genvar i = 0; i < 2; i++) begin : g_old_error
    localparam logic [3:0] STS = i == 0 ? STS_LINKRESET : STS_DISABLED;

    cover_adapter_state_stale_linkerror: cover property (rdi_sts == STS && error_is_old);

    cover_adapter_state_stale_linkerror_followed: cover property (rdi_sts == STS throughout
      (error_is_old ##1 fdi_sts == STS_RESET ##[1:$] fdi_sts == STS));
  end

  ///////////////////////////
  // Exit from down states //
  ///////////////////////////
  // An Active request leads to Reset. FDI may also leave LinkError after RDI
  // has left it, as software can clear the error. RDI goes to Reset then and
  // can already have left it before FDI can move, as an open stall ends first.
  wire exits_down = fdi_moves && fdi_sts == STS_RESET;
  logic rdi_error_over_q;
  wire rdi_error_over = rdi_sts != STS_LINKERROR &&
    (rdi_sts == STS_RESET || rdi_error_over_q);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) rdi_error_over_q <= 1'b0;
    else rdi_error_over_q <= rdi_error_over;
  end

  assert_adapter_state_down_exit_cause: assert property (
      exits_down |-> fdi_req_q == REQ_ACTIVE ||
        fdi_sts_q == STS_LINKERROR && $past(rdi_error_over)
  );

  // FDI stays in LinkError while RDI is in LinkError, whatever is requested.
  // RDI can be there for a second time while FDI is still in its first.
  assert_adapter_state_linkerror_exit_after_rdi: assert property (
      exits_down && fdi_sts_q == STS_LINKERROR |-> rdi_sts_q != STS_LINKERROR
  );

  cover_adapter_state_linkerror_again: cover property (
      fdi_sts == STS_LINKERROR throughout
        (rdi_sts == STS_RESET ##1 rdi_sts == STS_LINKERROR)
  );

  cover_adapter_state_linkerror_exit_late: cover property (
      exits_down && fdi_sts_q == STS_LINKERROR && rdi_sts_q != STS_RESET &&
        fdi_req_q != REQ_ACTIVE
  );

  // "No internal condition such as an error state" keeps FDI there any more. An
  // error that has just arrived can be too late to do so.
  assert_adapter_state_linkerror_exit_clean: assert property (
      exits_down && fdi_sts_q == STS_LINKERROR |->
        !($past(error_stands) && $past(error_stands, 2)) &&
        !($past(fdi_linkerror) && $past(fdi_linkerror, 2))
  );

  // "All necessary actions" are done, so RDI has been in that state or in a
  // higher one
  assert_adapter_state_linkreset_done: assert property (
      exits_down && fdi_sts_q == STS_LINKRESET |->
        $past(rdi_been_linkreset || rdi_been_disabled)
  );

  assert_adapter_state_disabled_done: assert property (
      exits_down && fdi_sts_q == STS_DISABLED |-> $past(rdi_been_disabled)
  );

  // RDI isn't requested to leave its state before that
  assert_adapter_state_down_shown_first: assert property (
      rdi_sts inside {STS_LINKRESET, STS_DISABLED} && rdi_sts == rdi_sts_q &&
      rdi_req == REQ_ACTIVE && rdi_req_q != REQ_ACTIVE |-> shown
  );

  assert_adapter_state_down_exit_comes: assert property (
      fdi_sts inside {STS_LINKRESET, STS_DISABLED} && fdi_req == REQ_ACTIVE |->
        s_eventually (fdi_req != REQ_ACTIVE ||
                      !(fdi_sts inside {STS_LINKRESET, STS_DISABLED}))
  );

  // Persistent error keeps FDI in LinkError. The error rules define which
  // errors do that.
  assert_adapter_state_linkerror_exit_comes: assert property (
      fdi_sts == STS_LINKERROR |-> s_eventually
        (fdi_req != REQ_ACTIVE || fdi_linkerror || error_stands ||
         rdi_sts == STS_LINKERROR || fdi_sts != STS_LINKERROR)
  );

  // FDI leaves LinkError after RDI without a request, as software can clear the
  // error. LinkReset and Disabled last until the Protocol Layer requests
  // Active.
  assert_adapter_state_follows_rdi_reset: assert property (
      rdi_sts == STS_RESET && fdi_sts == STS_LINKERROR |-> s_eventually
        (fdi_sts != STS_LINKERROR || rdi_sts != STS_RESET || fdi_linkerror ||
         error_stands)
  );

  ///////////////
  // LinkError //
  ///////////////
  assert_adapter_state_linkerror_follows: assert property (
      rdi_sts == STS_LINKERROR |-> s_eventually fdi_sts == STS_LINKERROR
  );

  // Time limit is a choice of this checker, as the spec has none. FDI waits
  // until the path for words is shut, and that path can have opened just before
  // RDI fell.
  localparam int LINKERROR_WITHIN = 2;
  if (verif_cfg_pkg::SEPARATE == 0) begin : g_follows_in_time
    assert_adapter_state_linkerror_in_time: assert property (
        (rdi_sts == STS_LINKERROR && fdi_active) [*LINKERROR_WITHIN] |=>
          !(rdi_sts == STS_LINKERROR && fdi_active)
    );
  end

  // The two flags for a Link that has ended agree while FDI is up
  assert_adapter_inv_behind_pending: assert property (
      left_behind && fdi_active |-> rdi_down_owed
  );

  // FDI doesn't stay up forever once RDI has left Active and Retrain, whatever
  // state RDI went to
  assert_adapter_state_behind_ends: assert property (
      left_behind && fdi_active |-> s_eventually !fdi_active
  );

  // LinkError needs no response. The proof step for this rule omits the
  // assumptions on the stall of the Protocol Layer, so the stall may never be
  // acknowledged.
  assert_adapter_state_linkerror_unanswered: assert property (
      rdi_sts == STS_LINKERROR |-> s_eventually !fdi_active
  );
  for (genvar i = 0; i < 4; i++) begin : g_behind
    localparam logic [3:0] LEFT_IN = i == 0 ? STS_LINKRESET :
      i == 1 ? STS_DISABLED : i == 2 ? STS_LINKERROR : STS_RESET;

    cover_adapter_state_behind_in: cover property (
        left_behind && fdi_active && rdi_sts == LEFT_IN ##[1:$]
          rdi_sts == LEFT_IN && !fdi_active
    );
  end

  // In the spec the stall serves "to interrupt the Flit transfers", and in Raw
  // Format to leave Active for "Retrain, PM, LinkReset or Disabled". It
  // therefore starts in Active and for one of these states, or for LinkError,
  // where the lower layer decides about a handshake.
  //
  // Power state is no cause, as every request for one is answered with PMNAK
  // and FDI doesn't move. A stall on RDI means that RDI may leave Active, and
  // FDI has to follow.
  wire stall_cause = linkreset_cause || disabled_cause ||
    fdi_req == REQ_RETRAIN || regs_retrain ||
    rdi_stallreq || rdi_stallack || rdi_leaves || !rdi_active ||
    fdi_linkerror || new_error || error_stands || rdi_linkerror;

  // Stall may have to wait for the previous one to end. A cause therefore
  // stays valid until a stall is over or FDI has left Active. A cause that
  // arrives as a stall ends belongs to the next one. A message counts inside
  // the Adapter only HEARS clocks after its last word on the pins.
  localparam int ENDS_IN = HEARS;
  logic stall_owed;
  logic [ENDS_IN-1:0] stall_cause_ago;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {stall_owed, stall_cause_ago} <= '0;
    end else begin
      stall_cause_ago <= {stall_cause_ago[ENDS_IN-2:0], stall_cause};
      stall_owed <= fdi_active && (stall_cause ||
        ($fell(fdi_stallreq) ? |stall_cause_ago : stall_owed));
    end
  end

  assert_adapter_state_stall_has_cause: assert property (
      $rose(fdi_stallreq) |->
        $past(fdi_active) && $past(stall_owed || stall_cause)
  );

  // Each cause that isn't from RDI, without any of the others
  wire [2:0] own_stall_cause = {fdi_req == REQ_RETRAIN || regs_retrain,
                                disabled_asked, linkreset_asked};
  localparam int STARTS_WITHIN = 5;
  for (genvar i = 0; i < 3; i++) begin : g_stall_for
    cover_adapter_state_stall_for: cover property (
        !stall_owed && !stall_cause ##1
        own_stall_cause == 3'b1 << i ##[1:STARTS_WITHIN]
          $rose(fdi_stallreq) && !rdi_stallreq && rdi_active
    );
  end

  // Stall that starts as RDI enters LinkError has to end like any other
  assert_adapter_state_late_stall_ends: assert property (
      rdi_sts == STS_LINKERROR && $rose(fdi_stallreq) |->
        s_eventually !fdi_stallreq
  );

  cover_adapter_state_late_stall: cover property (
      rdi_sts == STS_LINKERROR && rdi_sts_q != STS_LINKERROR &&
      $rose(fdi_stallreq) ##[1:$] $fell(fdi_stallreq)
  );

  // RDI isn't requested to leave LinkError before FDI is in it. The first cycle
  // can still show an earlier request.
  assert_adapter_state_linkerror_exit_waits: assert property (
      rdi_sts == STS_LINKERROR && rdi_sts_q == STS_LINKERROR &&
      rdi_req == REQ_ACTIVE |-> fdi_sts == STS_LINKERROR || rdi_linkerror
  );

  ////////////////////
  // Training start //
  ////////////////////
  // RDI shows its training on `pl_inband_pres`, and the Adapter answers with a
  // request. If the pin was never high in this Reset, only a change from NOP to
  // Active by the Protocol Layer starts a training. This change can come before
  // RDI is back in Reset, and it starts one training only.
  logic start_asked, inband_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {start_asked, inband_seen} <= '0;
    end else begin
      start_asked <= ask_active || start_asked && fdi_sts == STS_RESET &&
        !(rdi_sts_q == STS_RESET && rdi_sts != STS_RESET);
      inband_seen <= rdi_sts == STS_RESET &&
        (inband_seen || rdi_inband_pres);
    end
  end

  assert_adapter_state_start_cause: assert property (
      rdi_sts == STS_RESET && rdi_req == REQ_ACTIVE && rdi_req_q == REQ_NOP |->
        rdi_inband_pres || inband_seen || start_asked || ask_active
  );

  // An earlier request to leave Reset cancels the start, as FDI then requires a
  // new one
  assert_adapter_state_start_comes: assert property (
      ask_active && !$past(ask_active) && fdi_sts == STS_RESET &&
      rdi_sts == STS_RESET |->
        s_eventually (rdi_req != REQ_NOP || rdi_linkerror ||
                      rdi_sts != STS_RESET || fdi_sts != STS_RESET)
  );

  // Protocol Layer can send its request before RDI is back in Reset. It
  // doesn't repeat the request, so the training has to start once RDI is in
  // Reset.
  logic start_wanted;
  wire starts = rdi_sts == STS_RESET && rdi_req == REQ_ACTIVE;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      start_wanted <= 1'b0;
    end else begin
      start_wanted <= (ask_active || start_wanted) &&
        fdi_req == REQ_ACTIVE && fdi_sts == STS_RESET && !starts &&
        !rdi_linkerror && rdi_sts != STS_LINKERROR;
    end
  end

  assert_adapter_state_start_not_lost: assert property (
      start_wanted && rdi_sts == STS_RESET |-> s_eventually !start_wanted
  );

  cover_adapter_state_start_early: cover property (
      start_wanted && rdi_sts != STS_RESET ##[1:$] start_wanted && starts
  );

  cover_adapter_state_start_sent: cover property (
      ask_active && fdi_sts == STS_RESET && rdi_sts == STS_RESET &&
      rdi_req == REQ_NOP ##[1:$] rdi_req == REQ_ACTIVE && fdi_sts == STS_RESET
  );

  // "The Adapter must trigger this on RDI if the Protocol Layer has triggered
  // this", and the Protocol Layer may return to NOP after it. Another request
  // replaces it. RDI can be in any state in which the Link is down, and only an
  // Active request takes it out of those.
  logic start_given;
  wire rdi_holds = rdi_sts inside {STS_LINKRESET, STS_DISABLED};
  wire link_down = rdi_holds || rdi_sts == STS_RESET;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      start_given <= 1'b0;
    end else begin
      start_given <= (ask_active || start_given) &&
        fdi_req inside {REQ_NOP, REQ_ACTIVE} && fdi_sts == STS_RESET &&
        !starts && !rdi_linkerror && rdi_sts != STS_LINKERROR;
    end
  end

  // Handshake that the Protocol Layer hasn't ended yet comes first. It can
  // take any time, so the time limit starts after it. The limits are a choice
  // of this checker, as the spec has none.
  localparam int PASSED_ON_WITHIN = 4, ERROR_LEFT_WITHIN = 5, RX_SETTLED = 2,
    RX_ENDS_WITHIN = 3;
  wire rx_shut = !fdi_rx_req && !fdi_rx_sts;
  wire start_due = start_given && link_down && rx_shut &&
    rdi_sts == rdi_sts_q;

  // Valid request of the remote for LinkReset or Disabled has priority. It
  // takes FDI to that state and RDI has to follow. RDI leaves Reset for either
  // state only after a NOP, and an Active request in between would remove that
  // NOP.
  //
  // Once nothing is due for the remote and FDI is still in Reset, the time
  // restarts, so a request without an effect can't cancel the start. Only moves
  // that FDI has to make without further waiting count here. `theirs` shows
  // when a move is allowed, and can stay high forever with nothing left to do.
  wire they_go_first = has_to_go != '0;

  assert_adapter_state_start_passed_on: assert property (
      (start_due && !they_go_first) [*PASSED_ON_WITHIN] |->
        rdi_req == REQ_ACTIVE
  );

  // Such a request can't delay the start for long either, as FDI enters the
  // requested state
  wire start_held_back = start_due && they_go_first;

  assert_adapter_state_start_held_back_ends: assert property (
      start_held_back |-> ##[0:THEIRS_WITHIN - 1] !start_held_back
  );

  cover_adapter_state_start_held_back: cover property (
      start_held_back ##1 (start_given && they_go_first) [*0:$] ##1
        fdi_moves && fdi_sts == STS_DISABLED
  );

  // Request with bad parity requests nothing, so the start is still sent
  cover_adapter_state_start_beside_bad_request: cover property (
      rx_bad_down && (ask_active || start_given) ##1 start_given [*1:$] ##1
        starts
  );
  wire rx_open = start_given && link_down && fdi_rx_req && fdi_rx_sts;

  // Only the Protocol Layer can delay the start. With separate clocks the
  // receive clock has to stop the words first, and the spec has no limit for
  // that time.
  if (verif_cfg_pkg::SEPARATE == 0) begin : g_rx_ends_in_time
    assert_adapter_state_start_rx_ends: assert property (
        rx_open |=> ##[0:RX_ENDS_WITHIN - 1] !fdi_rx_req || !start_given
    );
  end else begin : g_rx_ends
    assert_adapter_state_start_rx_ends: assert property (
        rx_open |-> s_eventually (!fdi_rx_req || !start_given)
    );
  end

  assert_adapter_state_start_rx_stays_shut: assert property (
      (start_given && link_down) [*RX_SETTLED] ##0 !fdi_rx_req |=>
        !fdi_rx_req || !start_given
  );

  cover_adapter_state_start_after_nop: cover property (
      start_given && rdi_holds && fdi_req == REQ_NOP ##[1:$]
        start_given && rdi_holds && rdi_req == REQ_ACTIVE ##[1:$]
        start_given && starts
  );

  // Exit from LinkError needs "lp_state_req == Active and lp_linkerror =
  // 0", the minimum stay and no remaining error. A new local error can keep the
  // Link there.
  localparam int STAY = verif_cfg_pkg::LINK_ERROR_MIN;
  logic [$clog2(STAY + 1)-1:0] error_age;
  wire both_in_error = rdi_sts == STS_LINKERROR && fdi_sts == STS_LINKERROR;
  wire error_served = error_age == $bits(error_age)'(STAY);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) error_age <= '0;
    else if (!both_in_error) error_age <= '0;
    else if (!error_served) error_age <= error_age + 1'b1;
  end

  assert_adapter_state_linkerror_exit_passed_on: assert property (
      (error_served && both_in_error && fdi_req == REQ_ACTIVE &&
        !fdi_linkerror && !error_stands && !new_error && rx_shut &&
        !fdi_stallreq && !fdi_stallack) [*ERROR_LEFT_WITHIN] |->
          rdi_req == REQ_ACTIVE && !rdi_linkerror
  );

  cover_adapter_state_linkerror_exit_passed_on: cover property (
      rdi_sts == STS_LINKERROR && fdi_req == REQ_ACTIVE && rdi_req == REQ_NOP
        ##[1:$] rdi_sts == STS_LINKERROR && rdi_req == REQ_ACTIVE &&
        !rdi_linkerror
  );

  // Active request belongs to the LinkError in which it was made, and counts
  // only without an error. After a new error it has to be repeated. In the
  // first clock RDI can still sample a request that answers its training. That
  // request has no effect yet, as the exit needs the minimum stay first.
  //
  // Error in the registers can be one clock too new to keep the Link there,
  // as above.
  wire exit_held = !both_in_error || fdi_linkerror ||
    error_stands && $past(error_stands);
  wire exit_asks = !exit_held && fdi_req == REQ_ACTIVE;
  logic exit_asked;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) exit_asked <= 1'b0;
    else exit_asked <= exit_asks || exit_asked && !exit_held;
  end

  assert_adapter_state_linkerror_exit_requested: assert property (
      both_in_error && $past(both_in_error) && rdi_req == REQ_ACTIVE |->
        exit_asks || exit_asked || rdi_linkerror
  );

  // Request is present in the first clock of a register error, and has
  // ended when RDI is requested to leave
  cover_adapter_state_linkerror_exit_beside_error: cover property (
      both_in_error && $rose(error_stands) && fdi_req == REQ_ACTIVE ##1
      both_in_error && !error_stands && fdi_req != REQ_ACTIVE ##[0:$]
        both_in_error && rdi_req == REQ_ACTIVE
  );

  cover_adapter_state_linkerror_request_gone: cover property (
      both_in_error throughout (exit_asks ##[1:$] fdi_linkerror ##[1:$]
        !exit_held && !exit_asked && fdi_req != REQ_ACTIVE)
  );

  // The Adapter requests a Link that is present, and doesn't withdraw the
  // request while it waits. The first cycles are for the flops of RDI and for
  // earlier requests on FDI.
  localparam int ASKED_AFTER = 12;

  assert_adapter_state_link_requested_for: assert property (
      (rdi_sts == STS_RESET && fdi_sts == STS_RESET && rdi_inband_pres &&
        !rdi_down_owed && !rdi_disabled_owed) [*ASKED_AFTER] |->
          rdi_req == REQ_ACTIVE
  );

  // FDI in a down state keeps RDI down too, until the Protocol Layer
  // requests Active
  assert_adapter_state_answers_inband: assert property (
      rdi_sts == STS_RESET && rdi_inband_pres && !drops_data(fdi_sts) |->
        s_eventually (rdi_req == REQ_ACTIVE || rdi_sts != STS_RESET ||
                      !rdi_inband_pres || drops_data(fdi_sts))
  );

  //////////////////////////////
  // PMNAK for power requests //
  //////////////////////////////
  // The Adapter has neither L1 nor L2, so it never requests one from RDI. The
  // message rules check the same for requests to the remote.
  assert_adapter_state_no_power_request: assert property (
      !(rdi_req inside {REQ_L1, REQ_L2})
  );
  wire asks_power = fdi_req inside {REQ_L1, REQ_L2};

  assert_adapter_state_pmnak_cause: assert property (
      fdi_moves && fdi_sts == STS_PMNAK |-> fdi_req_q inside {REQ_L1, REQ_L2}
  );

  assert_adapter_state_pmnak_comes: assert property (
      fdi_sts == STS_ACTIVE && asks_power |-> s_eventually
        fdi_sts != STS_ACTIVE
  );

  assert_adapter_state_pmnak_left: assert property (
      fdi_moves && fdi_sts == STS_ACTIVE && fdi_sts_q == STS_PMNAK |->
        fdi_req_q == REQ_ACTIVE
  );

  assert_adapter_state_pmnak_ends: assert property (
      fdi_sts == STS_PMNAK && fdi_req == REQ_ACTIVE |-> s_eventually
        fdi_sts != STS_PMNAK
  );

  ////////////////////////////
  // Training status on FDI //
  ////////////////////////////
  // The spec has no time limit for this. The pin of FDI is a flop, and the
  // limit leaves room for one more flop before or after it.
  localparam int PASSED_WITHIN = 4;

  assert_adapter_state_recenter_passed: assert property (
      rdi_phyinrecenter [*PASSED_WITHIN] |-> fdi_phyinrecenter
  );

  // FDI also counts as recentering during a Retrain, and in Reset once RDI is
  // Active. A Retrain that ends sooner is shown as well.
  assert_adapter_state_recenter_in_retrain: assert property (
      (fdi_sts == STS_RETRAIN) [*PASSED_WITHIN] |-> fdi_phyinrecenter
  );

  assert_adapter_state_recenter_each_retrain: assert property (
      fdi_sts == STS_RETRAIN |-> ##[0:PASSED_WITHIN-1] fdi_phyinrecenter
  );

  assert_adapter_state_recenter_in_bring_up: assert property (
      (fdi_sts == STS_RESET && rdi_active) [*PASSED_WITHIN] |->
        fdi_phyinrecenter
  );

  // Pin doesn't fall in between, as RDI enters Active while the exchange is
  // still open
  assert_adapter_state_recenter_no_gap: assert property (
      fdi_sts == STS_RESET && fdi_sts_q == STS_RESET && rdi_active &&
      $past(fdi_phyinrecenter) |-> fdi_phyinrecenter
  );

  // `pl_inband_pres` may fall only when FDI enters a state in which the Link is
  // down, and it has to be low when a new exchange starts
  assert_adapter_state_inband_stays: assert property (
      fdi_sts == STS_RESET && fdi_sts_q == STS_RESET && $past(fdi_inband_pres)
        |-> fdi_inband_pres
  );

  assert_adapter_state_inband_gone: assert property (
      rdi_active && rdi_sts_q == STS_RESET |-> !fdi_inband_pres
  );

  // Pin "must de-assert" in the three states below as well, and in this
  // design it is low in every cycle of them
  assert_adapter_state_inband_low_below: assert property (
      fdi_sts inside {STS_LINKRESET, STS_DISABLED, STS_LINKERROR} |->
        !fdi_inband_pres
  );

  assert_adapter_state_recenter_done: assert property (
      fdi_active && fdi_sts_q == fdi_sts && !rdi_phyinrecenter &&
      !$past(rdi_phyinrecenter) |-> !fdi_phyinrecenter
  );

  //////////////////////////////////////
  // Full state sequences, each twice //
  //////////////////////////////////////
  sequence s_enter(logic [3:0] rdi_state);
    fdi_moves && fdi_sts == rdi_state;
  endsequence

  // From Active into the state and back to Active
  sequence s_round(logic [3:0] rdi_state);
    s_enter(rdi_state) ##[1:$] s_enter(STS_ACTIVE);
  endsequence

  cover_adapter_state_bring_up: cover property (s_enter(STS_ACTIVE));

  cover_adapter_state_retrain_twice: cover property (
      s_enter(STS_ACTIVE) ##[1:$] s_round(STS_RETRAIN) ##[1:$]
        s_round(STS_RETRAIN)
  );

  cover_adapter_state_linkreset_round: cover property (
      s_enter(STS_ACTIVE) ##[1:$] s_round(STS_LINKRESET)
  );

  cover_adapter_state_linkreset_twice: cover property (
      s_enter(STS_ACTIVE) ##[1:$] s_round(STS_LINKRESET) ##[1:$]
        s_enter(STS_LINKRESET)
  );

  cover_adapter_state_disabled_round: cover property (
      s_enter(STS_ACTIVE) ##[1:$] s_round(STS_DISABLED)
  );

  cover_adapter_state_disabled_twice: cover property (
      s_enter(STS_ACTIVE) ##[1:$] s_round(STS_DISABLED) ##[1:$]
        s_enter(STS_DISABLED)
  );

  cover_adapter_state_linkerror_round: cover property (
      s_enter(STS_ACTIVE) ##[1:$] s_round(STS_LINKERROR)
  );

  cover_adapter_state_linkerror_twice: cover property (
      s_enter(STS_ACTIVE) ##[1:$] s_round(STS_LINKERROR) ##[1:$]
        s_enter(STS_LINKERROR)
  );

  cover_adapter_state_linkreset_to_disabled: cover property (
      s_enter(STS_DISABLED) and fdi_sts_q == STS_LINKRESET
  );

  cover_adapter_state_pmnak_round: cover property (
      s_enter(STS_PMNAK) ##[1:$] s_enter(STS_ACTIVE)
  );

  // Stall of RDI can be in progress when a request is withdrawn
  wire rdi_stays_active = rdi_sts == STS_ACTIVE && rdi_sts_q == STS_ACTIVE;

  cover_adapter_state_linkreset_taken_back: cover property (
      rdi_stays_active && rdi_req_q == REQ_LINKRESET &&
        !(rdi_req inside {REQ_LINKRESET, REQ_DISABLED})
  );

  cover_adapter_state_disabled_taken_back: cover property (
      rdi_stays_active && rdi_req_q == REQ_DISABLED && rdi_req != REQ_DISABLED
  );

  cover_adapter_state_retrain_taken_back: cover property (
      rdi_stays_active && rdi_req_q == REQ_RETRAIN &&
        !(rdi_req inside {REQ_RETRAIN, REQ_LINKRESET, REQ_DISABLED})
  );

  cover_adapter_state_taken_back_in_stall: cover property (
      rdi_stays_active && rdi_stallreq && rdi_req_q inside {REQ_LINKRESET,
        REQ_DISABLED, REQ_RETRAIN} && rdi_req inside {REQ_NOP, REQ_ACTIVE}
  );
endmodule
