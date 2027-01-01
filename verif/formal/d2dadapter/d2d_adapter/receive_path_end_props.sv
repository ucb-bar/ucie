// Checks that the receive path to FDI closes only when no more words of the
// remote can arrive, or the Link is lost anyway.
//
// For LinkReset and Disabled "there is no hardware mechanism from the UCIe
// Adapter or Physical Layer to guarantee quiescence or graceful draining of
// transactions", so the wait for the last words of the remote is a feature of
// this Adapter and not a rule of the spec. It applies only in Active and
// Active.PMNAK, and is checked only there. In Reset and Retrain an agreement
// may close the path at once.

module receive_path_end_props (
  input logic clk,
  input logic rst,
  input logic rx_clk,
  input logic rx_rst,
  input logic [23:0] timeout_cycles,
  input logic rdi_active,

  // In Active or Active.PMNAK
  input logic fdi_active,

  // In Active or Retrain, and with a Link present
  input logic rdi_up,
  input logic inband_pres,
  input logic stall_req,

  // Remote has the local response for Active and its own request has
  // arrived, so its words may arrive. After that only the end of the Link
  // clears this, which is RDI in a down state, or in Reset without
  // `pl_inband_pres`. An agreement to go down doesn't, as words may be in
  // flight.
  input logic words_may_come,

  // LinkError has a cause that isn't handled yet. The rules of
  // adapter_errors_fv check that each one is handled within a few clocks.
  input logic error_cause,

  // On the sideband pins, the response of the remote to a local request for
  // LinkReset or Disabled, and the local response to one of the remote
  input logic they_agree,
  input logic we_agree,

  // Adapter keeps the receive path open, waits for the last words after its
  // response, and has waited for the full time
  input logic path_wanted,
  input logic holds,
  input logic hold_expired,

  // Word on RDI, and one on FDI
  input logic word_in,
  input logic word_out,

  // pl_error on RDI, and on FDI
  input logic error_in,
  input logic error_out,

  // `pl_rx_active_req` and `lp_rx_active_sts`, and both sampled at an edge of
  // the control clock, which opens the path
  input logic rx_req,
  input logic rx_sts,
  input logic way_open,

  // Not Raw Format, in which a word is on FDI at the edge at which it arrives
  input logic flits_in_use
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  logic they_agreed, agreed_in_link, we_agreed_in_link;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {they_agreed, agreed_in_link, we_agreed_in_link} <= '0;
    end else begin
      we_agreed_in_link <= rdi_up && (we_agree || we_agreed_in_link);
      they_agreed <= rdi_active && (they_agree || they_agreed);
      agreed_in_link <= rdi_up && (they_agree || agreed_in_link);
    end
  end

  // Stall isn't a reason. `pl_stallreq` stops only the local words, and it is
  // also raised for a Retrain, while the remote may still send until its own
  // stall. `pl_inband_pres` stays high "until Physical Layer determines the
  // Link is down", so without it the words are lost anyway.
  wire has_reason = !rdi_active || error_cause || !inband_pres ||
    $past(!rdi_active || error_cause || !inband_pres || they_agreed ||
      hold_expired);
  wire falls = $fell(path_wanted);
  wire in_use = words_may_come || $past(words_may_come);

  assert_receive_path_ends_with_reason: assert property (
      falls && in_use && $past(fdi_active) |-> has_reason
  );

  // Agreement to go down with FDI in Reset or Retrain is a separate reason.
  // The Adapter doesn't wait there, so words of the remote that are still in
  // flight are lost.
  wire agreed_outside_active = $past(!fdi_active &&
    (agreed_in_link || we_agreed_in_link));

  assert_receive_path_ends_outside_active: assert property (
      falls && in_use && !$past(fdi_active) |->
        has_reason || agreed_outside_active
  );

  // Before that there is no word to lose. The remote may have agreed to go down
  // already in Retrain, with RDI in Active again. With the local response the
  // remote goes down, and it can't be in Active. In Active of FDI the local
  // response alone isn't enough, as the Adapter waits there.
  assert_receive_path_ends_unused: assert property (
      falls && !in_use |->
        has_reason || $past(agreed_in_link) || agreed_outside_active
  );

  cover_receive_path_unused_by_local: cover property (
      falls && !in_use && !has_reason && !$past(agreed_in_link) &&
      agreed_outside_active
  );

  cover_receive_path_unused_by_remote: cover property (
      falls && !in_use && !has_reason && $past(agreed_in_link) &&
      !$past(we_agreed_in_link)
  );

  cover_receive_path_ends_outside_active: cover property (
      falls && in_use && !has_reason && agreed_outside_active
  );

  cover_receive_path_ends_in_use: cover property (falls && in_use && rdi_active);

  // While the path is kept open, everything from RDI is on FDI at the same
  // edge, including a bad word and an error without a word. The Adapter "just
  // forwards any pl_error indication received from the Physical Layer on FDI
  // such that it is pipeline matched to the data path". The rules above define
  // when the path may close.
  assert_receive_path_all_goes_up: assert property (
      @(posedge rx_clk) disable iff (rx_rst)
      path_wanted && way_open && !flits_in_use |->
        word_out == word_in && error_out == error_in
  );

  cover_receive_path_bad_word_up: cover property (
      @(posedge rx_clk) disable iff (rx_rst)
      path_wanted && way_open && word_in && error_in && word_out
  );

  // When words may arrive and the Receiver is open, the path is kept open, or
  // it has had a reason to close since `pl_rx_active_req` rose. This finds a
  // path that was never opened, as there is no falling edge then.
  wire rx_open = rx_req && rx_sts;
  wire reason_now = !rdi_active || error_cause || !inband_pres ||
    they_agreed || hold_expired ||
    !fdi_active && (agreed_in_link || we_agreed_in_link);
  logic reason_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) reason_seen <= 1'b0;
    else reason_seen <= rx_req && (reason_seen || reason_now);
  end

  assert_receive_path_open_is_wanted: assert property (
      rx_open && words_may_come && !path_wanted |-> reason_seen || reason_now
  );

  cover_receive_path_open_unwanted: cover property (
      rx_open && words_may_come && !path_wanted
  );

  // Hold lasts at least the timeout, from the last word of the local
  // response. RDI leaving Active is a separate reason to close the path, but
  // the hold may still expire just after it, and that has to be correct as
  // well. The count therefore continues without RDI. A second response during a
  // hold doesn't restart it, as the first one already makes the remote stop.
  localparam int AGE_WIDTH = $bits(timeout_cycles) + 1;

  // Most clocks from the pins to the start of the hold
  localparam int HOLD_WITHIN = 3;
  logic we_agreed;
  logic [AGE_WIDTH-1:0] last_for, last_for_d, agreed_for;
  always_comb begin
    last_for_d = last_for + AGE_WIDTH'(last_for != '1);
    if (we_agree) last_for_d = '0;
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {we_agreed, last_for, agreed_for} <= '0;
    end else begin
      we_agreed <= we_agree || we_agreed;
      last_for <= last_for_d;
      agreed_for <= !holds ? last_for_d :
        agreed_for + AGE_WIDTH'(agreed_for != '1);
    end
  end

  assert_receive_path_hold_full_time: assert property (
      hold_expired |-> we_agreed && $past(timeout_cycles) != '0 &&
        agreed_for >= AGE_WIDTH'($past(timeout_cycles))
  );

  // Each hold follows a recent response and not an old one
  assert_receive_path_hold_begins: assert property (
      $rose(holds) |-> we_agreed && agreed_for <= AGE_WIDTH'(HOLD_WITHIN)
  );

  cover_receive_path_hold_expires: cover property (hold_expired);

  cover_receive_path_ends_by_time: cover property (
      $past(hold_expired) && $fell(path_wanted) && rdi_active && !error_cause
  );

  cover_receive_path_ends_by_answer: cover property (
      they_agreed && $fell(path_wanted) && rdi_active && !error_cause
  );

  // First word of all arrives during the stall, so the first one on FDI is
  // that word
  logic had_word, held_word;
  always_ff @(posedge rx_clk or posedge rx_rst) begin
    if (rx_rst) begin
      {had_word, held_word} <= '0;
    end else begin
      had_word <= had_word || word_in;
      if (word_in && !had_word) held_word <= holds && stall_req && rdi_active;
    end
  end

  cover_receive_path_word_in_stall: cover property (
      @(posedge rx_clk) disable iff (rx_rst) held_word && word_out
  );

endmodule
