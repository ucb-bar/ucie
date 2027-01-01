// Checks the parameter exchange. Each side sends its capabilities once after
// RDI is up, and FDI comes up only if both sides advertise Raw Format.

module d2d_adapter_exchange_fv
  import sideband_packet_pkg::*;
(
  input logic clk,

  // Stands for the 8 ms of the spec, and 0 means no timeout
  input logic [23:0] timeout_cycles,

  // Timeout setting hasn't changed recently
  input logic timeout_steady,
  input logic rst,

  // Message of the remote counts only if its Link is present when it ends
  input logic inband_pres,
  input logic rdi_active,

  // RDI is in Active or Retrain, so the Link hasn't been down in between
  input logic rdi_up,
  input logic rdi_linkerror,
  input logic [3:0] rdi_req,
  input logic rdi_in_reset,
  input logic rdi_in_linkerror,
  input logic layer_asks_down,
  input logic fdi_active,
  input logic fdi_in_reset,

  // FDI is in LinkReset, Disabled or LinkError
  input logic fdi_down,

  // Or the two sides agreed on such a state
  input logic going_down,

  // Remote has requested LinkReset or Disabled and waits for the response
  input logic answer_owed,

  // RDI has returned no credit for the next message
  input logic credit_missing,
  input logic fdi_inband_pres,
  input logic fdi_protocol_vld,
  input logic tx_start,

  // RDI is Active, or was Active when a packet that starts now was created
  input logic starts_in_time,
  input logic [31:0] tx_word,
  input logic tx_done,
  input packet_t tx_packet,
  input logic rx_good,
  input packet_t rx_packet,

  // The two messages of the Active handshake, and the request of the remote
  input logic tx_req_active,
  input logic tx_rsp_active,
  input logic rx_req_active,
  input logic raw_format_enable,
  input logic exchange_success,
  input logic exchange_invalid,
  input logic caps_valid,
  input logic [63:0] caps_bits,
  input logic timeout_valid,
  input logic [3:0] timeout_code,

  // For the check that the Link comes up eventually
  output logic caps_seen,
  output logic caps_agree,
  output logic raw_format_on
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam logic [3:0] TIMEOUT_EXCHANGE = 4'b0001;

  ////////////////////////
  // Local capabilities //
  ////////////////////////
  wire [63:0] tx_data = data(tx_packet);
  wire [63:0] rx_data = data(rx_packet);
  wire tx_caps = tx_done && is_msg_64(tx_packet, CODE_ADV_CAP,
                                      SUB_CAP_ADAPTER);
  wire tx_caps_start = tx_start && tx_word[4:0] == OP_MESSAGE_64;

  // Reset of RDI starts a new exchange. A message from before that belongs to
  // the old one.
  logic was_in_reset, was_up, started;
  wire new_link = rdi_in_reset && !was_in_reset;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      was_in_reset <= 1'b1;
      {was_up, started} <= '0;
    end else begin
      was_in_reset <= rdi_in_reset;
      was_up <= rdi_up || was_up && !rdi_in_reset;
      started <= tx_caps_start && (rdi_up || was_up && !rdi_in_reset) ||
        started && !new_link;
    end
  end
  logic sent;
  logic [63:0] sent_caps;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      sent <= 1'b0;
      sent_caps <= '0;
    end else if (new_link) begin
      sent <= 1'b0;
      sent_caps <= '0;
    end else if (tx_caps && started) begin
      sent <= 1'b1;
      sent_caps <= tx_data;
    end
  end

  assert_adapter_exchange_after_rdi_active: assert property (
      tx_caps_start |-> starts_in_time
  );

  assert_adapter_exchange_sent_once: assert property (tx_caps && started |-> !sent);

  // Training can end in the same clock in which RDI goes to LinkError, so
  // `pl_inband_pres` can rise there. An exchange needs an Active RDI, so no
  // exchange starts or ends there. A pass from while RDI was up can still be in
  // flight to FDI.
  logic inband_q, false_start_q;
  wire false_rise = rdi_in_linkerror && inband_pres && !inband_q;
  wire false_start = false_rise || false_start_q && !rdi_active;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) {inband_q, false_start_q} <= '0;
    else {inband_q, false_start_q} <= {inband_pres, false_start};
  end

  assert_adapter_exchange_false_start_silent: assert property (
      false_start |-> !tx_caps_start
  );

  assert_adapter_exchange_false_start_no_result: assert property (
      false_start && !$past(rdi_up) |->
        !$rose(exchange_success) && !$rose(exchange_invalid)
  );

  assert_adapter_exchange_false_start_no_timeout: assert property (
      false_start |-> !$rose(timeout_valid && timeout_code == TIMEOUT_EXCHANGE)
  );

  cover_adapter_exchange_false_start: cover property (false_rise);

  cover_adapter_exchange_false_start_caps: cover property (
      false_start && rdi_in_linkerror && rx_caps
  );

  cover_adapter_exchange_link_after_false_start: cover property (
      false_start ##[1:$] $rose(exchange_success)
  );

  // Each Link has one exchange, also if the last one failed before the local
  // message was sent. A false start is no new Link, so the count continues
  // through it.
  localparam int MANY = 3;
  logic [$clog2(MANY+1)-1:0] caps_q;
  wire link_starts = inband_pres && !inband_q && !rdi_in_linkerror;
  wire [$clog2(MANY+1)-1:0] caps_out = link_starts ? '0 : caps_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) caps_q <= '0;
    else if (tx_caps && caps_out != '1) caps_q <= caps_out + 1'b1;
    else caps_q <= caps_out;
  end

  // FDI can still be Active from the previous Link if the Protocol Layer is
  // slow with its stall. The exchange for it was part of that Link.
  logic left_behind_q;
  wire left_behind = fdi_active && (left_behind_q || !rdi_up);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) left_behind_q <= 1'b0;
    else left_behind_q <= left_behind;
  end

  assert_adapter_exchange_one_caps: assert property (
      fdi_active && inband_pres && !left_behind |-> caps_out == 1'b1
  );

  cover_adapter_exchange_left_behind: cover property (left_behind && link_starts);

  assert_adapter_exchange_no_second: assert property (
      tx_caps && inband_pres |-> caps_out == '0
  );

  // Message is sent whatever the remote does, even if it sends nothing
  assert_adapter_exchange_caps_eventually_sent: assert property (
      rdi_active && !sent |-> s_eventually (sent || !rdi_active)
  );

  cover_adapter_exchange_sent_after_layer: cover property (
      rdi_active throughout (!sent && layer_asks_down ##[1:$] !sent &&
        !layer_asks_down ##[1:$] tx_caps)
  );

  // Register bit decides, and it can change during the check
  logic raw_was_0, raw_was_1;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) {raw_was_0, raw_was_1} <= '0;
    else if (rdi_in_reset) begin
      {raw_was_0, raw_was_1} <=
        {!raw_format_enable, raw_format_enable};
    end else begin
      {raw_was_0, raw_was_1} <= {raw_was_0 || !raw_format_enable,
                                      raw_was_1 || raw_format_enable};
    end
  end

  assert_adapter_exchange_raw_bit: assert property (
      tx_caps && started |->
        tx_data[CAP_RAW_FORMAT] ? raw_was_1 : raw_was_0
  );

  cover_adapter_exchange_raw_off: cover property (
      tx_caps && !tx_data[CAP_RAW_FORMAT]
  );

  // Register block receives the bits that were sent, once. The log entry of
  // a message that ends when RDI is back in Reset belongs to the previous Link.
  logic caps_logged;
  logic [63:0] logged_caps;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      caps_logged <= 1'b0;
      logged_caps <= '0;
    end else if (new_link) begin
      caps_logged <= 1'b0;
      logged_caps <= '0;
    end else if (caps_valid && (sent || tx_caps && started)) begin
      caps_logged <= 1'b1;
      logged_caps <= caps_bits;
    end
  end

  assert_adapter_exchange_logged_right: assert property (
      sent && caps_logged |-> logged_caps == sent_caps
  );

  assert_adapter_exchange_logged_once: assert property (caps_valid |-> !caps_logged);

  // "Hardware updates the bits corresponding to the data bits it sent." Each
  // message that was sent is therefore logged, also if RDI goes down directly
  // after it, and nothing else is logged. The time limit is a choice of this
  // checker.
  localparam int LOGGED_WITHIN = 4;
  logic log_owed;
  logic [63:0] owed_caps;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      log_owed <= 1'b0;
      owed_caps <= '0;
    end else begin
      log_owed <= (tx_caps || log_owed) && !caps_valid;
      if (tx_caps) owed_caps <= tx_data;
    end
  end

  assert_adapter_exchange_sent_caps_logged: assert property (
      tx_caps |-> ##[0:LOGGED_WITHIN] caps_valid
  );

  assert_adapter_exchange_logged_cause: assert property (caps_valid |->
    tx_caps && caps_bits == tx_data || log_owed && caps_bits == owed_caps);

  cover_adapter_exchange_logged_rdi_left: cover property (
      tx_caps && rdi_active ##1 !rdi_up ##[0:LOGGED_WITHIN] caps_valid
  );

  /////////////////////////
  // Remote capabilities //
  /////////////////////////
  // The RDI of the remote can be Active before the local one, so its message
  // can arrive first. A second message changes nothing. A message that ends
  // after its Link doesn't count for the next one.
  wire any_caps = rx_good && is_msg_64(rx_packet, CODE_ADV_CAP,
    SUB_CAP_ADAPTER) && msginfo(rx_packet) != INFO_STALL;
  wire rx_caps = any_caps && inband_pres;
  logic got_q;
  logic [63:0] got_caps_q;
  wire got = got_q || rx_caps;
  wire [63:0] got_caps = got_q ? got_caps_q : rx_data;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      got_q <= 1'b0;
      got_caps_q <= '0;
    end else begin
      got_q <= rx_caps || got_q && !new_link && inband_pres;
      got_caps_q <= got_q && !new_link ? got_caps_q : rx_data;
    end
  end

  // Message from one Link doesn't count for the next
  cover_adapter_exchange_caps_end_with_link: cover property (
      caps_agree && rdi_active ##[1:$] rdi_in_reset ##[1:$] rdi_active && !got
  );

  // Other capabilities of the remote don't matter, except those that are
  // refused
  assign caps_seen = got;
  assign caps_agree = got && got_caps[CAP_RAW_FORMAT] &&
    got_caps[CAP_STREAMING] && got_caps[CAP_STACK0] &&
    !got_caps[CAP_RETIMER];
  assign raw_format_on = raw_format_enable && !raw_was_0;
  wire agrees = sent && sent_caps[CAP_RAW_FORMAT] && caps_agree;
  wire settled = sent && got;

  // Once the local capabilities message has started, its words follow without a
  // gap, so it counts as sent. Its content is checked as soon as it is known.
  wire done_right = caps_agree &&
    (sent ? sent_caps[CAP_RAW_FORMAT] : started);

  /////////////////////
  // Exchange result //
  /////////////////////
  // A result that is reached in the cycle in which the Link ends is still shown
  // in the next cycle. The report may then stay until RDI is down.
  wire done_right_lately = done_right || $past(done_right);

  assert_adapter_exchange_success_right: assert property (
      exchange_success && rdi_up &&
      (inband_pres && $past(inband_pres) || !$past(exchange_success)) |->
        done_right_lately
  );

  // "Once Stage 2 is complete, the Adapter must follow a sequence of steps in
  // order to [...] complete Parameter Exchanges". Each Link therefore has its
  // own exchange, and none starts with the result of the last one.
  assert_adapter_exchange_no_stale_result: assert property (
      rdi_up && !started |-> !exchange_success
  );

  cover_adapter_exchange_next_after_result: cover property (
      exchange_success ##[1:$] rdi_in_reset ##[1:$] tx_caps_start
  );

  // Pass of this Link. It reaches FDI after a handshake of the FDI clocks.
  logic passed_q;
  wire passed = done_right_lately || passed_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) passed_q <= 1'b0;
    else passed_q <= passed && exchange_success && !new_link;
  end

  // Once FDI shows that a Link is present this has to stay, so an exchange that
  // passed with RDI up is still shown completely after RDI has gone down. The
  // result is late, so it can rise as RDI goes down. This ends with both pins
  // high, or with the end of the Link that it was for.
  logic pass_open_q;
  wire passes = $rose(exchange_success) && done_right_lately &&
    (rdi_up || $past(rdi_up));
  wire pass_open = passes || pass_open_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      pass_open_q <= 1'b0;
    end else begin
      pass_open_q <= pass_open && !fdi_down && !new_link &&
        !(fdi_inband_pres && fdi_protocol_vld);
    end
  end

  assert_adapter_exchange_false_start_not_shown: assert property (
      false_start && ($rose(fdi_inband_pres) || $rose(fdi_protocol_vld)) |->
        pass_open
  );

  cover_adapter_exchange_false_start_stale_pass: cover property (
      false_start && !$past(exchange_success) && $rose(fdi_protocol_vld)
  );

  assert_adapter_exchange_success_comes: assert property (
      agrees && rdi_active |-> s_eventually (exchange_success || !rdi_active)
  );

  assert_adapter_exchange_inband_after: assert property (
      $rose(fdi_inband_pres) |-> passed && $past(rdi_up)
  );

  // `pl_protocol_vld` can rise a clock after `pl_inband_pres`, when that Link
  // has just ended
  assert_adapter_exchange_protocol_after: assert property (
      $rose(fdi_protocol_vld) |-> passed || pass_open
  );

  cover_adapter_exchange_protocol_late: cover property (
      $rose(fdi_protocol_vld) && !passed
  );

  // Active handshake is the next step, so an early request of the remote
  // waits. A message from the previous Link can still be sent while RDI is
  // down. RDI stays up for a while after `pl_inband_pres` has fallen, and this
  // doesn't end an exchange.
  logic settled_right_q;
  wire settled_right = done_right || settled_right_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      settled_right_q <= 1'b0;
    end else begin
      settled_right_q <= settled_right && !new_link &&
        (inband_pres || rdi_up);
    end
  end

  assert_adapter_exchange_request_after: assert property (
      tx_req_active && rdi_up |-> settled_right
  );

  assert_adapter_exchange_answer_after: assert property (
      tx_rsp_active && rdi_up |-> settled_right
  );

  cover_adapter_exchange_request_after_early: cover property (
      rdi_active throughout (rx_req_active && !done_right ##[1:$] tx_req_active)
  );

  cover_adapter_exchange_answer_after_early: cover property (
      rdi_active throughout (rx_req_active && !done_right ##[1:$] tx_rsp_active)
  );
  logic agreed_q;
  wire agreed = agrees || agreed_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) agreed_q <= 1'b0;
    else agreed_q <= agreed && !new_link && (inband_pres || rdi_up);
  end

  assert_adapter_exchange_active_after: assert property (
      fdi_active && !$past(fdi_active) |-> agreed
  );

  cover_adapter_exchange_active_after_presence: cover property (
      fdi_active && !$past(fdi_active) && !agrees
  );

  // Protocol Layer may wait for both pins before it sends a request
  assert_adapter_exchange_result_shown_on_fdi: assert property (
      exchange_success && rdi_active && fdi_in_reset |-> s_eventually
        (fdi_inband_pres && fdi_protocol_vld || !rdi_active || !fdi_in_reset)
  );

  // Result is stable until FDI or RDI is down. After that only a new
  // exchange gives a new result.
  logic result_gone;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      result_gone <= 1'b0;
    end else begin
      result_gone <= !new_link &&
        (result_gone || rdi_up && $past(exchange_success) &&
          !exchange_success);
    end
  end

  assert_adapter_exchange_result_fixed: assert property (
      $past(exchange_success) && rdi_up && $past(rdi_up && inband_pres) &&
      inband_pres && !fdi_down |->
        exchange_success
  );

  assert_adapter_exchange_result_once: assert property (
      $rose(exchange_success) |-> !result_gone || new_link
  );

  /////////////////////
  // Failed exchange //
  /////////////////////
  // An exchange that can't succeed is reported once, and the Link goes down.
  // This includes a Retimer, as the Adapter doesn't count the credits that it
  // needs.
  logic invalid_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) invalid_seen <= 1'b0;
    else if (new_link) invalid_seen <= 1'b0;
    else invalid_seen <= invalid_seen || exchange_invalid;
  end

  // Missing capability of the remote decides the result before the local
  // message is sent. A missing local capability doesn't.
  assert_adapter_exchange_invalid_right: assert property (
      exchange_invalid |->
        got && (!caps_agree || sent && !sent_caps[CAP_RAW_FORMAT])
  );

  assert_adapter_exchange_invalid_once: assert property (
      exchange_invalid |-> !invalid_seen
  );
  wire refused = settled && !agrees;

  assert_adapter_exchange_invalid_reported: assert property (
      refused && rdi_active |-> s_eventually (invalid_seen || !rdi_active)
  );

  assert_adapter_exchange_refused_goes_down: assert property (
      refused && rdi_active |-> s_eventually !rdi_active
  );

  cover_adapter_exchange_invalid_parameters: cover property (exchange_invalid);

  cover_adapter_exchange_retimer_remote_refused: cover property (refused && got_caps[CAP_RETIMER] &&
    got_caps[CAP_RAW_FORMAT] ##[1:$] rdi_linkerror);

  // This report needs no timer
  cover_adapter_exchange_retimer_reported: cover property (
      (timeout_cycles == '0) throughout (sent && !got ##[1:$]
        exchange_invalid && got_caps[CAP_RETIMER] &&
        got_caps[CAP_RAW_FORMAT])
  );

  ////////////////////
  // Exchange timer //
  ////////////////////
  // The timer counts only while RDI is Active and restarts with every Stall
  // form. A Stall whose last word arrived in the last TAKEN cycles can still be
  // in flight inside the Adapter, so it doesn't have to count yet.
  localparam int TAKEN = 8;
  localparam int AGE_WIDTH = $bits(timeout_cycles) + 1;
  wire [AGE_WIDTH-1:0] latest = AGE_WIDTH'(timeout_cycles) +
    AGE_WIDTH'(timeout_cycles / 2);
  wire rx_stall = rx_good && opcode(rx_packet) == OP_MESSAGE_64 &&
    msgcode(rx_packet) inside {CODE_ADV_CAP, CODE_FIN_CAP} &&
    msgsubcode(rx_packet) inside {SUB_CAP_ADAPTER, SUB_CAP_CXL,
                                  SUB_CAP_MULTI} &&
    msginfo(rx_packet) == INFO_STALL;

  // With a shorter timeout the tolerance doesn't cover the delay from the pins
  wire long_enough = timeout_cycles >= 24'(2 * TAKEN);
  wire exchange_timeout = timeout_valid && timeout_code == TIMEOUT_EXCHANGE;
  logic timed_out;
  logic [AGE_WIDTH-1:0] age;
  logic [TAKEN-1:0] stall_ago;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      timed_out <= 1'b0;
      age <= '0;
      stall_ago <= '0;
    end else if (new_link) begin
      timed_out <= 1'b0;
      age <= '0;
      stall_ago <= '0;
    end else begin
      timed_out <= timed_out || exchange_timeout;
      stall_ago <= TAKEN'({stall_ago, rx_stall});
      if (stall_ago[TAKEN-1] && age > AGE_WIDTH'(TAKEN)) begin
        age <= AGE_WIDTH'(TAKEN);
      end else if (rdi_active && !exchange_success && age != '1) begin
        age <= age + 1'b1;
      end
    end
  end

  assert_adapter_exchange_timeout_not_early: assert property (
      exchange_timeout && timeout_steady |-> timeout_cycles != '0 &&
        age >= timeout_cycles
  );

  // Only while the exchange has no result. A second report can occur if the PHY
  // goes through Retrain before LinkError.
  assert_adapter_exchange_timeout_open: assert property (
      $rose(exchange_timeout) |->
        !exchange_success && !invalid_seen && (!timed_out || rdi_linkerror)
  );

  // Time is "for successful Parameter Exchange completion", so a completed
  // exchange has no timeout, also if `pl_inband_pres` falls after it and RDI
  // stays Active
  logic finished;
  logic [AGE_WIDTH-1:0] absent_age;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {finished, absent_age} <= '0;
    end else begin
      finished <= !new_link && (finished || exchange_success && !timed_out);
      if (!finished || !rdi_active || inband_pres) absent_age <= '0;
      else if (absent_age != '1) absent_age <= absent_age + 1'b1;
    end
  end

  assert_adapter_exchange_no_timeout_after: assert property (
      $rose(exchange_timeout) |-> !finished
  );

  cover_adapter_exchange_absent_after_finish: cover property (
      timeout_steady && long_enough && absent_age > latest
  );

  // Once the two sides agree on a down state the exchange is abandoned
  wire overdue = rdi_active && !exchange_success && !finished && !timed_out &&
    !invalid_seen && !rdi_linkerror && !going_down && timeout_steady &&
    long_enough && !rx_stall && stall_ago == '0 && age >= latest;

  // `pl_inband_pres` "must stay 1b until Physical Layer determines the Link is
  // down (i.e., the Link Training State Machine transitions to TrainError or
  // Reset)". From then on RDI goes to LinkError without a request, so an open
  // exchange has no remote to wait for.
  logic link_lost_q;
  wire link_lost = rdi_up && (!inband_pres || link_lost_q);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) link_lost_q <= 1'b0;
    else link_lost_q <= link_lost;
  end

  // Response that agrees to a down state ends the exchange as well. The
  // timeout applies from the clock in which the sideband of RDI accepts that
  // response. The spec has no limit for the credit that it needs, so only the
  // clocks without a credit are added. The PHY of this die returns the credit
  // (assert_config_port_credit_returns), so the remote has no influence on it.
  logic [AGE_WIDTH-1:0] answer_held_for;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) answer_held_for <= '0;
    else if (!answer_owed) answer_held_for <= '0;
    else if (credit_missing && answer_held_for != '1) begin
      answer_held_for <= answer_held_for + 1'b1;
    end
  end
  wire [AGE_WIDTH:0] latest_on_link = latest + {1'b0, answer_held_for};

  assert_adapter_exchange_timeout_comes_on_link: assert property (
      overdue && !link_lost && age >= latest_on_link |-> exchange_timeout
  );

  cover_adapter_exchange_answer_held: cover property (
      overdue && !link_lost && answer_held_for != '0
  );

  cover_adapter_exchange_timeout_on_link: cover property (exchange_timeout && !link_lost);

  cover_adapter_exchange_overdue_off_link: cover property (overdue && link_lost);

  // Lost Link gives no pass any more. A pass that is shown with the pin low
  // was decided in the last clock with the pin high, from the messages up to
  // then.
  logic right_on_link_q;
  wire right_on_link = inband_pres ? done_right : right_on_link_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) right_on_link_q <= 1'b0;
    else right_on_link_q <= right_on_link && !new_link;
  end

  assert_adapter_exchange_lost_link_no_pass: assert property (
      $rose(exchange_success) && !inband_pres |-> right_on_link
  );

  cover_adapter_exchange_lost_link_pass: cover property (
      $rose(exchange_success) && !inband_pres
  );

  // Timeout takes RDI to LinkError, and later messages don't change that.
  // The time limit is a choice of this checker, as the spec only requires that
  // it happens.
  localparam int LINKERROR_AFTER = 4;

  assert_adapter_exchange_timeout_linkerror: assert property (
      exchange_timeout |-> ##[0:LINKERROR_AFTER] rdi_linkerror || !rdi_active
  );

  // Timeout report ends in the clock in which RDI leaves Active
  assert_adapter_exchange_timeout_ends: assert property (!rdi_active |-> !exchange_timeout);

  // Result after the timeout has no effect, as LinkError is due
  assert_adapter_exchange_timeout_final: assert property (
      timed_out && exchange_success |->
        rdi_linkerror || rdi_in_linkerror
  );

  cover_adapter_exchange_caps_after_timeout: cover property (
      timed_out && rdi_active && rx_caps
  );

  // Stall of a message that this exchange doesn't use counts as well
  cover_adapter_exchange_other_stall: cover property (
      rx_stall && !is_msg_64(rx_packet, CODE_ADV_CAP, SUB_CAP_ADAPTER) ##[1:$]
        exchange_timeout
  );

  cover_adapter_exchange_timed_out: cover property (exchange_timeout);

  cover_adapter_exchange_timeout_after_retrain: cover property (
      rdi_active && !sent ##[1:$] rdi_up && !rdi_active ##[1:$]
        exchange_timeout
  );

  ////////////////////////
  // Exchange sequences //
  ////////////////////////
  cover_adapter_exchange_early_caps: cover property (
      rx_caps && !rdi_active ##[1:$] $rose(exchange_success)
  );

  // Message from the previous Link arrives late, and the next Link still
  // comes up
  cover_adapter_exchange_caps_too_late: cover property (
      any_caps && !inband_pres ##[1:$] !got && rdi_active ##[1:$]
        $rose(exchange_success)
  );

  cover_adapter_exchange_remote_first: cover property (
      rx_caps && rdi_active && !sent ##[1:$] $rose(exchange_success)
  );

  cover_adapter_exchange_local_first: cover property (
      sent && !got ##[1:$] $rose(exchange_success)
  );

  cover_adapter_exchange_second_exchange: cover property (
      $rose(exchange_success) ##[1:$] $rose(exchange_success)
  );

endmodule
