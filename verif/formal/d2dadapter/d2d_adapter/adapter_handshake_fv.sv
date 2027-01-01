// Checks the link state requests and responses between the two Adapters. The
// request of each side is answered, and a request without an answer ends in a
// timeout.

module adapter_handshake_fv
  import sideband_packet_pkg::*;
#(
  // In cycles, for the 1 us and 2 us of a PMNAK
  parameter int PMNAK_FLOOR = 16,
  parameter int PMNAK_DEADLINE = 32,

  // Longest time from the creation of a message to its last word on `lp_cfg`
  parameter int IN_FLIGHT = 1
) (
  input logic clk,

  // Stands for the 8 ms of the spec, and 0 means no timeout
  input logic [23:0] timeout_cycles,

  // Timeout setting hasn't changed recently
  input logic timeout_steady,
  input logic rst,
  input logic rdi_active,

  // Link is up, so RDI is in Active or Retrain
  input logic rdi_up,

  // Requests of the remote count only if their Link is present when they end.
  // Those for LinkReset and Disabled also count while the Link trains.
  input logic inband_pres,
  input logic link_there,

  // Remote has requested Active, and FDI hasn't been Active since the
  // response to it
  input logic their_request_counts,

  // RDI has just left Active, or is down
  input logic round_ends,

  // `lp_cfg` waits for a credit
  input logic no_credit,

  // `lp_cfg` is in use, or the PHY lets no packet start
  input logic cfg_busy,

  // Local side has requested Disabled, and LinkReset
  input logic [1:0] ours_down,

  // Protocol Layer has requested them, without any other cause
  input logic [1:0] layer_asks,

  // The Adapter requests LinkError from RDI
  input logic asks_linkerror,

  // RDI is in LinkReset, Disabled or LinkError
  input logic link_down,
  input logic fdi_active,

  // `lp_state_req` is Active on FDI
  input logic fdi_req_active,

  // Request came after a NOP in the current state of FDI
  input logic fdi_asks_active,
  input logic link_over,
  input logic fdi_to_linkreset,
  input logic fdi_to_disabled,

  // RDI has been in the state since then, and FDI still has to show it
  input logic linkreset_to_show,
  input logic disabled_to_show,

  // FDI is in LinkReset or in Disabled
  input logic fdi_is_down,

  // FDI is in LinkReset, Disabled or LinkError
  input logic fdi_down_or_error,
  input logic rdi_in_retrain,
  input logic fdi_in_retrain,
  input logic fdi_in_reset,
  input logic exchange_done,

  // Capabilities of the remote have arrived on this Link and are compatible
  input logic remote_fits,
  input logic receiver_open,

  // First word of a packet on `lp_cfg`, and its last word
  input logic tx_start,
  input logic tx_done,
  input packet_t tx_packet,
  input logic rx_good,
  input packet_t rx_packet,
  input logic timeout_valid,
  input logic [3:0] timeout_code,
  input logic [2:0] timeout_state,

  // LinkReset or Disabled is agreed, or FDI is already in one of them or in
  // LinkError
  output logic going_down,

  // Local request was sent and has no answer, and a Stall for it arrives
  output logic request_open,
  output logic request_stalls
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  wire tx_message = tx_done && opcode(tx_packet) == OP_MESSAGE;
  wire rx_message = rx_good && opcode(rx_packet) == OP_MESSAGE;
  wire tx_req = tx_message && msgcode(tx_packet) == CODE_ADAPTER0_REQ;
  wire tx_rsp = tx_message && msgcode(tx_packet) == CODE_ADAPTER0_RSP;
  wire [7:0] tx_sub = msgsubcode(tx_packet);
  wire [7:0] rx_sub = msgsubcode(rx_packet);

  // Only the Active request and the responses have a Stall form
  wire rx_stall = msginfo(rx_packet) == INFO_STALL;
  wire rx_req = rx_message && msgcode(rx_packet) == CODE_ADAPTER0_REQ &&
    rx_sub inside {SUB_ACTIVE, SUB_L1, SUB_L2, SUB_LINKRESET, SUB_DISABLE} &&
    !(rx_sub == SUB_ACTIVE && rx_stall);
  wire rx_rsp = rx_message && msgcode(rx_packet) == CODE_ADAPTER0_RSP;
  function automatic logic is_power(logic [7:0] sub);
    return sub inside {SUB_L1, SUB_L2};
  endfunction

  /////////////////////////////////////////
  // Remote requests and local responses //
  /////////////////////////////////////////
  // No response is sent without a request. A Retrain doesn't clear the count,
  // as the response to an earlier request can be sent after it, and the RDI of
  // the remote can leave Retrain before the local one. A response from before
  // the end of the Link can still be in flight for a while, but isn't allowed
  // in the next Link.
  logic was_down;
  wire next_link = was_down && rdi_active;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) was_down <= 1'b1;
    else was_down <= !rdi_up || was_down && !rdi_active;
  end
  wire rx_req_active = rx_req && rx_sub == SUB_ACTIVE && inband_pres;
  wire rx_req_power = rx_req && is_power(rx_sub) && inband_pres;
  wire rx_req_down = rx_req && !is_power(rx_sub) && rx_sub != SUB_ACTIVE &&
    link_there;
  wire tx_rsp_active = tx_rsp && tx_sub == SUB_ACTIVE;
  wire tx_refusal = tx_rsp && tx_sub == SUB_PMNAK;

  localparam int ANSWERS = 4, COUNT_WIDTH = 4;
  localparam logic [ANSWERS-1:0][7:0] ANSWER_SUBS =
    {SUB_DISABLE, SUB_LINKRESET, SUB_PMNAK, SUB_ACTIVE};
  wire [ANSWERS-1:0] asks = {
    rx_req_down && rx_sub == SUB_DISABLE,
    rx_req_down && rx_sub == SUB_LINKRESET, rx_req_power, rx_req_active};

  // Requests for LinkReset and Disabled also stay open while a Link only trains
  wire link_gone = link_down || !inband_pres;
  wire down_gone = link_down || !link_there;
  wire [ANSWERS-1:0] gone = {down_gone, down_gone, link_gone, link_gone};
  for (genvar i = 0; i < ANSWERS; i++) begin : g_answer
    logic [COUNT_WIDTH-1:0] open, late;
    wire answers = tx_rsp && tx_sub == ANSWER_SUBS[i];

    // Remote that never waits for a response could overflow the count
    wire [COUNT_WIDTH-1:0] open_now =
      open + COUNT_WIDTH'(asks[i] && open != '1);
    wire on_its_way;
    seen_lately #(.WINDOW(IN_FLIGHT)) u_late (
      .clk, .rst, .now(gone[i] && open_now != '0), .held_up(no_credit),
      .clear(next_link), .lately(on_its_way));
    wire from_open = answers && !gone[i] && open != '0;
    wire [COUNT_WIDTH-1:0] late_now = (next_link ? '0 : late) +
      (gone[i] ? open_now : '0);
    always_ff @(posedge clk or posedge rst) begin
      if (rst) begin
        {open, late} <= '0;
      end else begin
        open <= gone[i] ? '0 : open_now - COUNT_WIDTH'(from_open);
        late <= !on_its_way ? '0 :
          late_now - COUNT_WIDTH'(answers && !from_open && late_now != '0);
      end
    end

    assert_adapter_handshake_answer_requested: assert property (
        answers |-> open != '0 || late != '0
    );
  end

  assert_adapter_handshake_answer_known: assert property (
      tx_rsp |-> tx_sub inside {SUB_ACTIVE, SUB_PMNAK, SUB_LINKRESET,
                                SUB_DISABLE}
  );

  // Request of the remote stays open until it is answered, as the spec
  // allows "one outstanding message", also through a Retrain. The remote can't
  // repeat it before that.
  logic active_owed;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      active_owed <= 1'b0;
    end else begin
      active_owed <= rx_req_active ||
        active_owed && !tx_rsp_active && !link_down && inband_pres;
    end
  end

  // Response is due once the capabilities are compatible, as the spec makes
  // "successful parameter negotiation with the remote Link partner" the
  // condition for this handshake. An early request counts from then on. The
  // rules of the exchange cover a remote with incompatible capabilities or
  // without any.
  assert_adapter_handshake_active_answered: assert property (
      active_owed && remote_fits && rdi_active |->
        s_eventually (!active_owed || !rdi_active)
  );

  cover_adapter_handshake_active_pending_early: cover property (
      rx_req_active && !remote_fits ##1
        (active_owed && rdi_active && !rx_req_active) [*1:$] ##0 remote_fits
  );

  cover_adapter_handshake_active_answered_after_retrain: cover property (
      active_owed && rdi_up && !rdi_active ##[1:$] tx_rsp_active
  );

  // Request for the parity feature is answered too, with a refusal. The
  // remote can wait for that before it lets RDI leave Retrain, so the answer is
  // also due in Retrain.
  logic parity_open;
  wire rx_parity = rx_message && msgcode(rx_packet) == CODE_PARITY_REQ &&
    inband_pres;
  wire tx_parity = tx_message && msgcode(tx_packet) == CODE_PARITY_RSP;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      parity_open <= 1'b0;
    end else begin
      parity_open <= rx_parity ||
        parity_open && !tx_parity && !round_ends && inband_pres;
    end
  end
  wire parity_late;
  seen_lately #(.WINDOW(IN_FLIGHT)) u_parity_late (
    .clk, .rst, .now(parity_open && (round_ends || !inband_pres)),
    .held_up(no_credit), .clear(next_link), .lately(parity_late));

  assert_adapter_handshake_parity_answer_requested: assert property (
      tx_parity |-> parity_open || parity_late
  );

  assert_adapter_handshake_parity_refused: assert property (
      parity_open && rdi_up |->
        s_eventually (tx_parity || round_ends || !inband_pres)
  );

  // Retrain drops no request, so the answer is still due after it. The remote
  // has at most one open request, so no two share an answer.
  logic parity_owed;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      parity_owed <= 1'b0;
    end else begin
      parity_owed <= rx_parity ||
        parity_owed && !tx_parity && !link_down && inband_pres;
    end
  end

  assert_adapter_handshake_parity_answered: assert property (
      parity_owed && rdi_up |-> s_eventually (!parity_owed || !rdi_up)
  );

  cover_adapter_handshake_parity_refused_in_retrain: cover property (
      rdi_up && !rdi_active throughout (rx_parity ##[1:$] tx_parity)
  );

  cover_adapter_handshake_active_answered_twice: cover property (
      tx_rsp_active ##1 (fdi_active throughout
        (rx_req_active ##[1:$] tx_rsp_active))
  );

  cover_adapter_handshake_active_requested_in_retrain: cover property (
      rdi_up && !rdi_active && rx_req_active ##[1:$] tx_rsp_active
  );

  // Remote doesn't need a second request for this side to reach Active,
  // whether the first is answered before or after the Retrain
  cover_adapter_handshake_remote_over_retrain: cover property (
      rdi_up && !rx_req_active throughout (active_owed && !rdi_active ##[1:$]
        tx_rsp_active ##[1:$] $rose(fdi_active))
  );

  cover_adapter_handshake_answer_over_retrain: cover property (
      rdi_up && !rx_req_active throughout (tx_rsp_active && rdi_active &&
        !fdi_active ##[1:$] !rdi_active ##[1:$] $rose(fdi_active))
  );

  // Timer of the remote for a power request continues through a Retrain, so
  // the refusal is still due after it. Only the end of the Link removes it. The
  // answer is due only in Active, as "the time is only counted during the
  // Adapter LSM being in Active state". A request that arrives in Reset is
  // recorded until then.
  logic power_owed;
  wire refuses = tx_refusal && power_owed;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      power_owed <= 1'b0;
    end else begin
      power_owed <= rx_req_power ||
        power_owed && !tx_refusal && !link_down && inband_pres;
    end
  end

  assert_adapter_handshake_power_answered: assert property (
      power_owed && fdi_active |-> s_eventually (!power_owed || !fdi_active)
  );

  cover_adapter_handshake_power_answered_after_retrain: cover property (
      power_owed && !rdi_active && !link_gone ##[1:$] refuses
  );

  // Retrain doesn't end a request for LinkReset or Disabled either, as both
  // states can be entered from Retrain.
  localparam int DOWN_KINDS = 2, LINKRESET = 0, DISABLE = 1;
  localparam logic [DOWN_KINDS-1:0][7:0] DOWN_SUBS = {SUB_DISABLE,
                                                      SUB_LINKRESET};
  logic [DOWN_KINDS-1:0] down_owed;
  for (genvar i = 0; i < DOWN_KINDS; i++) begin : g_down
    wire answers_down = tx_rsp && tx_sub == DOWN_SUBS[i];
    always_ff @(posedge clk or posedge rst) begin
      if (rst) begin
        down_owed[i] <= 1'b0;
      end else begin
        down_owed[i] <= rx_req_down && rx_sub == DOWN_SUBS[i] ||
          down_owed[i] && !answers_down && !link_down && link_there;
      end
    end

    assert_adapter_handshake_down_answered: assert property (
        down_owed[i] |-> s_eventually !down_owed[i]
    );

    cover_adapter_handshake_down_answered_after_retrain: cover property (
        down_owed[i] && !rdi_active && !link_down ##[1:$] answers_down &&
          down_owed[i]
    );
  end

  //////////////////////////////////////
  // Active messages around a Retrain //
  //////////////////////////////////////
  // A packet on `lp_cfg` is completed even if RDI leaves Active. A packet that
  // starts later belongs to the new handshake, except in the first cycles, in
  // which a flop still holds the old status.
  localparam int RETRAIN_SEEN = 2;
  logic rdi_active_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) rdi_active_q <= 1'b0;
    else rdi_active_q <= rdi_active;
  end
  wire leaves_active = rdi_active_q && !rdi_active;
  wire just_left;
  seen_lately #(.WINDOW(RETRAIN_SEEN)) u_just_left (
    .clk, .rst, .now(leaves_active), .held_up(1'b0), .clear(1'b0),
    .lately(just_left));
  logic from_before_q;
  wire from_before = from_before_q || leaves_active;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) from_before_q <= 1'b0;
    else if (tx_start) from_before_q <= just_left;
    else from_before_q <= from_before;
  end

  // Receiver has opened since the last Retrain, and in this Link, before
  // the remote is notified that it may send. FDI closes the receiver before
  // Retrain. An error can close the receiver while the message is in flight,
  // and a message sent while the Link ends has no meaning for the next Link.
  logic opened_q, opened_before, told_open;
  logic [1:0] in_retrain_q;
  wire [1:0] in_retrain = {fdi_in_retrain, rdi_in_retrain};
  wire opens_anew = (in_retrain & ~in_retrain_q) != '0 || next_link;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {opened_q, opened_before, in_retrain_q, told_open} <= '0;
    end else begin
      opened_q <= (receiver_open || opened_q) && !opens_anew;
      if (leaves_active) opened_before <= opened_q;
      in_retrain_q <= in_retrain;
      if (tx_start) begin
        told_open <= opened_q ||
          just_left && (leaves_active ? opened_q : opened_before);
      end
    end
  end

  assert_adapter_handshake_receiver_first: assert property (
    tx_rsp_active |-> told_open);

  /////////////////////////////////////////
  // Local requests and remote responses //
  /////////////////////////////////////////
  // The requests for Active, LinkReset and Disabled share one message code, and
  // only one of them may be open. A Retrain or a down state of FDI is no
  // exception. With RDI down no remote can receive a request, so a message sent
  // then doesn't block the next one.
  //
  // Message that arrives or is sent can take up to TAKEN clocks to count
  // everywhere inside
  localparam int TAKEN = 8;
  logic open_q, asked_nobody;
  logic [7:0] open_sub;
  function automatic logic goes_down(logic [7:0] sub);
    return sub inside {SUB_LINKRESET, SUB_DISABLE};
  endfunction
  wire rx_final = rx_rsp && !rx_stall;
  wire answered = open_q && rx_final && rx_sub == open_sub;
  wire open_ends = !rdi_up;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {open_q, asked_nobody} <= '0;
      open_sub <= '0;
    end else if (tx_req) begin
      open_q <= 1'b1;
      asked_nobody <= !rdi_up;
      open_sub <= tx_sub;
    end else if (answered || open_ends) open_q <= 1'b0;
  end

  // Once the response to a request for LinkReset or Disabled was sent or
  // received, neither side waits for Active any more. FDI can follow later, as
  // the Protocol Layer has to close its receiver first. The record lasts until
  // RDI is down as well.
  logic agreed_down;
  wire agrees_down = answered && goes_down(open_sub) ||
    tx_rsp && goes_down(tx_sub);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) agreed_down <= 1'b0;
    else agreed_down <= rdi_up && (agreed_down || agrees_down);
  end
  assign going_down = agreed_down || agrees_down || fdi_down_or_error;

  // Answer can arrive while the next request is already being sent, and
  // that request then started too early
  logic open_at_start;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) open_at_start <= 1'b0;
    else if (tx_start) begin
      open_at_start <= open_q && !open_ends && !asked_nobody;
    end
  end

  assert_adapter_handshake_one_request: assert property (
      tx_req |-> (!open_q || open_ends || asked_nobody) && !open_at_start
  );

  // Each Active request of the Adapter needs one of the Protocol Layer, and in
  // Retrain a new one. An early request counts, even if it was withdrawn.
  logic active_asked;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      active_asked <= 1'b0;
    end else begin
      active_asked <= !fdi_active && !link_over &&
        (active_asked || fdi_asks_active);
    end
  end

  // Active request that is wanted only after a down state was agreed isn't
  // sent any more. An earlier one can still be queued.
  logic active_may_leave;
  logic [TAKEN-1:0] agreed_ago;
  wire agreed_long = agreed_down && agreed_ago == '1;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {active_may_leave, agreed_ago} <= '0;
    end else begin
      agreed_ago <= TAKEN'({agreed_ago, agreed_down});
      active_may_leave <= active_asked && !agreed_long ||
        active_may_leave && !(tx_req && tx_sub == SUB_ACTIVE);
    end
  end

  assert_adapter_handshake_no_active_after_agreed: assert property (
      tx_req && tx_sub == SUB_ACTIVE && agreed_long |-> active_may_leave
  );

  cover_adapter_handshake_active_requested_after_agreed: cover property (
      agreed_long && !active_may_leave && active_asked && rdi_active
  );

  // Request of the Adapter can still be queued after that, but not once FDI
  // has reached Active
  wire asked_lately;
  seen_lately #(.WINDOW(IN_FLIGHT)) u_asked_lately (
    .clk, .rst, .now(active_asked), .held_up(no_credit),
    .clear(fdi_active), .lately(asked_lately));

  assert_adapter_handshake_active_requested: assert property (
      tx_req && tx_sub == SUB_ACTIVE |-> asked_lately
  );

  // Request is sent each time RDI is in Active and Active is wanted, so there
  // is a new one after a Retrain. It has to wait for the answer to the old one.
  logic asked_this_round;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      asked_this_round <= 1'b0;
    end else begin
      asked_this_round <= rdi_active && (asked_this_round ||
        tx_req && tx_sub == SUB_ACTIVE && !from_before);
    end
  end
  wire wants_active = rdi_active && exchange_done && active_asked &&
    fdi_req_active && !asked_this_round;

  assert_adapter_handshake_active_request_comes: assert property (
      wants_active && !open_q |-> s_eventually (!wants_active || open_q)
  );

  // Local request stays open over a Retrain and is answered, and only the
  // next request leads to Active. A second Retrain doesn't change that.
  wire ours_waits = open_q && open_sub == SUB_ACTIVE;

  cover_adapter_handshake_local_over_retrain: cover property (
      rdi_up throughout (ours_waits && !rdi_active ##[1:$]
        answered && ours_waits ##[1:$] tx_req && tx_sub == SUB_ACTIVE ##[1:$]
        $rose(fdi_active))
  );

  cover_adapter_handshake_local_over_two_retrains: cover property (
      (rdi_up && ours_waits throughout (!rdi_active ##1 rdi_active ##[1:$]
        !rdi_active ##[1:$] answered)) ##[1:$] $rose(fdi_active)
  );

  // LinkReset and Disabled need the remote while the Link is up. Either the
  // local request was answered, or the request of the remote was. A state that
  // RDI had before this Link still has to be shown and needs no agreement in
  // this Link.

  // RDI is sampled by a flop, so it has to be up this long to count
  localparam int SEEN_AFTER = 3;
  logic linkreset_agreed, disabled_agreed;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) {linkreset_agreed, disabled_agreed} <= '0;
    else if (!rdi_up) begin
      {linkreset_agreed, disabled_agreed} <= '0;
    end else begin
      if (answered && open_sub == SUB_LINKRESET ||
          tx_rsp && tx_sub == SUB_LINKRESET) linkreset_agreed <= 1'b1;
      if (answered && open_sub == SUB_DISABLE ||
          tx_rsp && tx_sub == SUB_DISABLE) disabled_agreed <= 1'b1;
    end
  end

  assert_adapter_handshake_linkreset_agreed: assert property (
      rdi_up [*SEEN_AFTER] ##0 fdi_to_linkreset |->
        linkreset_agreed || linkreset_to_show
  );

  assert_adapter_handshake_disabled_agreed: assert property (
      rdi_up [*SEEN_AFTER] ##0 fdi_to_disabled |->
        disabled_agreed || disabled_to_show
  );

  cover_adapter_handshake_linkreset_pending: cover property (
      rdi_up [*SEEN_AFTER] ##0 fdi_to_linkreset && !linkreset_agreed
  );

  cover_adapter_handshake_disabled_pending: cover property (
      rdi_up [*SEEN_AFTER] ##0 fdi_to_disabled && !disabled_agreed
  );

  // Response without a request changes nothing. It arrives while the Link is
  // up and stays up, or while the local request exists but wasn't sent yet.
  wire unasked = rx_final && rx_sub inside {SUB_LINKRESET, SUB_DISABLE} &&
    !(open_q && open_sub == rx_sub);

  cover_adapter_handshake_unasked_ignored: cover property (
      unasked && fdi_active ##1 fdi_active [*8]
  );

  cover_adapter_handshake_active_requested_again: cover property (
      fdi_active ##1 !fdi_active && rdi_up ##[1:$]
        tx_req && tx_sub == SUB_ACTIVE
  );

  cover_adapter_handshake_unasked_before_local: cover property (
      unasked ##[1:4] tx_req && tx_sub == SUB_LINKRESET
  );

  cover_adapter_handshake_linkreset_by_us: cover property (
      answered && open_sub == SUB_LINKRESET ##[1:$] fdi_to_linkreset
  );

  cover_adapter_handshake_linkreset_by_them: cover property (
      down_owed[LINKRESET] ##[1:$] fdi_to_linkreset
  );

  cover_adapter_handshake_disabled_by_us: cover property (
      answered && open_sub == SUB_DISABLE ##[1:$] fdi_to_disabled
  );

  cover_adapter_handshake_disabled_by_them: cover property (
      down_owed[DISABLE] ##[1:$] fdi_to_disabled
  );

  // Both sides request the same state at once
  cover_adapter_handshake_linkreset_crossed: cover property (
      open_q && open_sub == SUB_LINKRESET && down_owed[LINKRESET]
        ##[1:$] fdi_to_linkreset
  );

  // Each side requests a different state, and Disabled has priority
  cover_adapter_handshake_local_linkreset_remote_disabled: cover property (
      open_q && open_sub == SUB_LINKRESET && down_owed[DISABLE]
        ##[1:$] fdi_to_disabled
  );

  cover_adapter_handshake_local_disabled_remote_linkreset: cover property (
      open_q && open_sub == SUB_DISABLE && down_owed[LINKRESET]
        ##[1:$] fdi_to_disabled
  );

  //////////////////////////////
  // PMNAK for power requests //
  //////////////////////////////
  // Both limits count while both states are Active. "If pl_state_sts = Active
  // and lp_state_req = Active and it remains this way for 1us" defines the
  // lower limit, so it doesn't apply once the local side requests another
  // state.
  //
  // Request that arrives "after it has transitioned to Retrain" is refused at
  // once. There the upper limit counts as well, in the clocks in which a
  // message can be sent. The spec has no number for "immediately", so this
  // limit is a choice of this checker.
  localparam int PM_WIDTH = $clog2(PMNAK_DEADLINE + 2);
  logic [PM_WIDTH-1:0] pm_age;
  logic pm_steady;
  logic pm_in_retrain;
  wire pm_in_active = rdi_active && fdi_active;
  wire pm_counts = pm_in_active || pm_in_retrain && rdi_up && !no_credit;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      pm_age <= '0;
      pm_steady <= 1'b1;
      pm_in_retrain <= 1'b0;
    end else if (rx_req_power) begin
      pm_age <= '0;
      pm_steady <= 1'b1;
      pm_in_retrain <= fdi_in_retrain;
    end else begin
      if (pm_counts && pm_age != '1) pm_age <= pm_age + 1'b1;
      pm_steady <= pm_steady && pm_in_active && fdi_req_active;
    end
  end

  assert_adapter_handshake_pmnak_floor: assert property (
      refuses && pm_steady && pm_in_active && fdi_req_active |->
        pm_age >= PM_WIDTH'(PMNAK_FLOOR - 1)
  );

  assert_adapter_handshake_pmnak_deadline: assert property (
      power_owed && pm_counts |-> pm_age <= PM_WIDTH'(PMNAK_DEADLINE - 1)
  );

  // In Retrain the Adapter "must immediately respond" to a request that arrives
  // there
  assert_adapter_handshake_power_answered_in_retrain: assert property (
      power_owed && pm_in_retrain && fdi_in_retrain |->
        s_eventually (!power_owed || !fdi_in_retrain)
  );

  // Request that arrives in Reset, long before it can be refused
  logic pm_in_reset;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) pm_in_reset <= 1'b0;
    else if (rx_req_power) pm_in_reset <= fdi_in_reset;
    else pm_in_reset <= pm_in_reset && power_owed;
  end

  cover_adapter_handshake_pmnak_for_one_in_reset: cover property (
      pm_in_reset && fdi_active && refuses
  );

  cover_adapter_handshake_pmnak_in_retrain: cover property (
      pm_in_retrain && refuses && fdi_in_retrain
  );

  cover_adapter_handshake_pmnak_again: cover property (
      refuses ##[1:$] refuses
  );

  cover_adapter_handshake_pmnak_after_retrain: cover property (
      power_owed && rdi_active ##1 !rdi_active && rdi_up ##[1:$]
        tx_rsp && tx_sub == SUB_PMNAK
  );

  ////////////////////////////////
  // Timeouts of local requests //
  ////////////////////////////////
  localparam logic [3:0] TIMEOUT_EXCHANGE = 4'b0001, TIMEOUT_RESPONSE = 4'b0010,
    TIMEOUT_ACTIVE = 4'b0011;
  localparam logic [2:0] STATE_ACTIVE = 3'b001, STATE_LINKRESET = 3'b100,
    STATE_DISABLE = 3'b101;

  // Tolerance allows a timer to run half as long again
  localparam int AGE_WIDTH = $bits(timeout_cycles) + 1;
  wire [AGE_WIDTH-1:0] latest = AGE_WIDTH'(timeout_cycles) +
    AGE_WIDTH'(timeout_cycles / 2);

  // Cycles since the request was sent or the last Stall arrived. The count
  // continues through a Retrain, as the request stays open. A Stall whose last
  // word arrived in the last TAKEN cycles can still be in flight inside the
  // Adapter, so it doesn't have to count yet.
  logic [AGE_WIDTH-1:0] open_age;
  logic [TAKEN-1:0] stall_ago;
  wire rx_own_stall = open_q && rx_rsp && rx_stall && rx_sub == open_sub;
  assign request_open = open_q;
  assign request_stalls = rx_own_stall;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) stall_ago <= '0;
    else if (tx_req || !open_q) stall_ago <= '0;
    else stall_ago <= TAKEN'({stall_ago, rx_own_stall});
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) open_age <= '0;
    else if (tx_req || !open_q) open_age <= '0;
    else if (stall_ago[TAKEN-1] && open_age > AGE_WIDTH'(TAKEN)) begin
      open_age <= AGE_WIDTH'(TAKEN);
    end else if (open_age != '1) open_age <= open_age + 1'b1;
  end

  // Answer, or the end of the Link, takes up to TAKEN cycles from the pins
  // to the timer. For the same number of cycles the request that has ended can
  // still time out.
  wire closes = open_q && (tx_req || answered || open_ends);
  logic [TAKEN-1:0] closed_ago;
  logic [AGE_WIDTH-1:0] closed_age;
  logic [7:0] closed_sub;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {closed_ago, closed_age, closed_sub} <= '0;
    end else begin
      closed_ago <= TAKEN'({closed_ago, closes});
      if (closes) begin
        closed_age <= open_age == '1 ? open_age : open_age + 1'b1;
        closed_sub <= open_sub;
      end else if (closed_age != '1) closed_age <= closed_age + 1'b1;
    end
  end
  wire open_long = open_q && open_age >= timeout_cycles;
  wire closed_long = closed_ago != '0 && closed_age >= timeout_cycles;
  wire response_timeout = timeout_valid && timeout_code == TIMEOUT_RESPONSE;

  // With a shorter timeout the tolerance doesn't cover the delay from the pins
  wire long_enough = timeout_cycles >= 24'(2 * TAKEN);

  // Request that can't be sent has the 8 ms too, as a PHY that never accepts
  // it would otherwise block the Link without an error. A timeout is therefore
  // allowed without a request on `lp_cfg`, or with one that was just sent, if
  // no packet could start for that long. This includes the time with
  // `pl_inband_pres` low. A few free cycles between two packets don't end it.
  logic [AGE_WIDTH-1:0] busy_age;
  logic [TAKEN-1:0] busy_ago;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) busy_ago <= '0;
    else busy_ago <= TAKEN'({busy_ago, cfg_busy});
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) busy_age <= '0;
    else if (!cfg_busy && busy_ago == '0) busy_age <= '0;
    else if (busy_age != '1) busy_age <= busy_age + 1'b1;
  end

  // State was also requested that long ago, and no request for it was sent
  // since. A message stays queued if the state is no longer wanted. While
  // another request is open it can't be sent, and its time hasn't started. The
  // order is Active, LinkReset and Disabled.
  logic [TAKEN-2:0] open_ago;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) open_ago <= '0;
    else open_ago <= open_q ? $bits(open_ago)'({open_ago, 1'b1}) : '0;
  end
  wire open_a_while = open_q && open_ago == '1;
  localparam int KINDS = 3;
  localparam logic [KINDS-1:0][7:0] KIND_SUB = {SUB_DISABLE, SUB_LINKRESET,
                                                SUB_ACTIVE};
  localparam logic [KINDS-1:0][2:0] KIND_STATE = {STATE_DISABLE,
    STATE_LINKRESET, STATE_ACTIVE};
  wire [KINDS-1:0] asked = {ours_down, active_asked};
  logic [KINDS-1:0] kept_in;
  for (genvar i = 0; i < KINDS; i++) begin : g_kept_in
    // Active request that was in flight as RDI left Active doesn't belong to
    // the next round
    wire leaves = tx_req && tx_sub == KIND_SUB[i] &&
      !(from_before && !goes_down(tx_sub));
    logic has_left, asked_q;
    wire wanted = asked[i] || asked_q;
    logic [AGE_WIDTH-1:0] unsent_age;
    always_ff @(posedge clk or posedge rst) begin
      if (rst) begin
        {has_left, asked_q} <= '0;
        unsent_age <= '0;
      end else begin
        has_left <= wanted && !round_ends && (has_left || leaves);
        asked_q <= wanted && !has_left && !link_over;
        if (!wanted || open_a_while) unsent_age <= '0;
        else if (unsent_age != '1) unsent_age <= unsent_age + 1'b1;
      end
    end
    assign kept_in[i] = unsent_age + 24'(TAKEN) >= timeout_cycles &&
      (!has_left || open_q && open_age < AGE_WIDTH'(TAKEN));
  end
  wire busy_long = busy_age + 24'(TAKEN) >= timeout_cycles;
  wire [KINDS-1:0] may_time_out = busy_long ? kept_in : '0;

  assert_adapter_handshake_timeout_not_early: assert property (
      response_timeout && timeout_steady |-> timeout_cycles != '0 &&
        (open_long || closed_long || may_time_out != '0)
  );

  // Timeout that was reported can fall again with a late Stall. It counts as
  // reported until the time restarts.
  logic response_given;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      response_given <= 1'b0;
    end else begin
      response_given <= open_q && !tx_req && !stall_ago[TAKEN-1] &&
        (response_given || response_timeout);
    end
  end

  // Stall that has just ended restarts the time, even if it hasn't passed
  // through the Adapter yet. One report is enough, as after any timeout RDI
  // goes to LinkError and only the first is logged.
  logic reported;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) reported <= 1'b0;
    else reported <= rdi_active && (reported || timeout_valid);
  end
  wire stall_counts = rx_own_stall || stall_ago != '0;

  // Once the remote has requested LinkReset or Disabled, Active needs no answer
  // any more. This holds from that request on and not only from the response to
  // it.
  wire let_off = open_sub == SUB_ACTIVE && (going_down || down_owed != '0);

  // `pl_inband_pres` "must stay 1b until Physical Layer determines the Link is
  // down", so after its fall no remote can answer, and an internal error is
  // logged. RDI has to go to LinkError for that, so the exception holds only
  // while the Adapter requests LinkError. The pin can fall while the request is
  // still being sent.
  logic [TAKEN-1:0] present_ago;
  logic present_in_wait;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {present_ago, present_in_wait} <= '0;
    end else begin
      present_ago <= TAKEN'({present_ago, inband_pres});
      present_in_wait <= inband_pres ||
        (tx_req ? present_ago != '0 : present_in_wait);
    end
  end
  wire remote_gone = present_in_wait && !inband_pres && asks_linkerror;

  assert_adapter_handshake_timeout_comes: assert property (
      open_q && !asked_nobody && !let_off && !remote_gone &&
      rdi_active && timeout_steady && long_enough && !stall_counts &&
      open_age >= latest |-> timeout_valid || reported || response_given
  );

  // Same rule for a Link that was present the whole time since the request.
  // `pl_inband_pres` "must stay 1b until Physical Layer determines the Link is
  // down (i.e., the Link Training State Machine transitions to TrainError or
  // Reset)". From then on RDI goes to LinkError without a request, and no
  // answer is expected.
  logic on_link_q;
  wire on_link = on_link_q && inband_pres;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) on_link_q <= 1'b0;
    else on_link_q <= inband_pres && (tx_req || on_link_q);
  end
  wire overdue = open_q && !asked_nobody && !let_off && rdi_active &&
    timeout_steady && long_enough && !stall_counts && open_age >= latest;

  assert_adapter_handshake_timeout_comes_on_link: assert property (
      on_link && overdue |-> timeout_valid || reported || response_given
  );

  cover_adapter_handshake_overdue_on_link: cover property (on_link && overdue);

  cover_adapter_handshake_overdue_off_link: cover property (
    !inband_pres && overdue);

  cover_adapter_handshake_remote_gone: cover property (
      remote_gone && overdue && !(timeout_valid || reported || response_given)
  );

  cover_adapter_handshake_overdue_requests_linkerror: cover property (
      inband_pres && asks_linkerror && overdue
  );

  cover_adapter_handshake_let_off_answered: cover property (
      open_q && let_off && !going_down ##[1:$] open_q && going_down
  );

  cover_adapter_handshake_let_off_ends: cover property (
      open_q && let_off ##[1:$] !let_off && open_q && rdi_active
  );

  // Pin doesn't rise again before RDI is down, so the exception ends with
  // the Link. The PHY guarantees this
  // (assume_rdi_phy_inband_pres_rises_after_training).
  assert_adapter_handshake_link_gone_for_good: assert property (
      rdi_up && !inband_pres ##1 rdi_up |-> !inband_pres
  );

  cover_adapter_handshake_timeout_taken_back: cover property (
      open_q && rdi_active && timeout_steady && long_enough &&
      open_age >= latest && !response_timeout
  );

  // "All sideband requests that expect a response have an 8ms timeout", and the
  // error means "8ms has elapsed for Adapter handshakes". A request that is
  // never sent has no last word to count from. Its time therefore starts when
  // it is wanted and no other local request is open, whatever blocks it then. A
  // request of the remote for LinkReset or Disabled ends the need for the local
  // one, and Disabled has priority over LinkReset.
  wire [KINDS-1:0] wants = !rdi_active ? '0 : layer_asks[1] ? 3'b100 :
    layer_asks[0] ? 3'b010 : {2'b00, wants_active};
  logic gave_up;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) gave_up <= 1'b0;
    else gave_up <= rdi_active && (gave_up || response_timeout);
  end
  for (genvar i = 0; i < KINDS; i++) begin : g_unsent
    wire stuck = wants[i] && !g_kept_in[i].has_left && !open_q &&
      !(going_down && KIND_SUB[i] == SUB_ACTIVE) &&
      down_owed == '0 && timeout_steady && !asks_linkerror && !gave_up;
    logic [AGE_WIDTH-1:0] stuck_age;
    always_ff @(posedge clk or posedge rst) begin
      if (rst) stuck_age <= '0;
      else if (!stuck) stuck_age <= '0;
      else if (stuck_age != '1) stuck_age <= stuck_age + 1'b1;
    end

    assert_adapter_handshake_unsent_timeout_comes: assert property (
        stuck && long_enough && stuck_age >= latest |->
          timeout_valid || reported
    );

    cover_adapter_handshake_unsent_timeout: cover property (
        stuck && long_enough && stuck_age >= timeout_cycles && response_timeout
    );
  end

  // The timeout reports the state that was requested
  function automatic logic [2:0] state_of(logic [7:0] sub);
    return sub == SUB_LINKRESET ? STATE_LINKRESET :
      sub == SUB_DISABLE ? STATE_DISABLE : STATE_ACTIVE;
  endfunction
  logic [KINDS-1:0] state_kept_in;
  always_comb begin
    for (int i = 0; i < KINDS; i++) begin
      state_kept_in[i] = may_time_out[i] && timeout_state == KIND_STATE[i];
    end
  end

  assert_adapter_handshake_timeout_state: assert property (
      response_timeout && timeout_steady |->
        open_long && timeout_state == state_of(open_sub) ||
        closed_long && timeout_state == state_of(closed_sub) ||
        state_kept_in != '0
  );

  // Request that is created as the last one ends has its own full time and
  // takes over nothing from the last one. TAKEN covers the delay from the pins
  // to the timer.
  logic [AGE_WIDTH-1:0] since_last;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) since_last <= '1;
    else if (closes) since_last <= '0;
    else if (since_last != '1) since_last <= since_last + 1'b1;
  end

  assert_adapter_handshake_next_full_time: assert property (
      response_timeout && timeout_steady &&
      timeout_state != state_of(closed_sub) |->
        since_last >= AGE_WIDTH'(timeout_cycles) ||
        since_last + AGE_WIDTH'(TAKEN) >= AGE_WIDTH'(timeout_cycles)
  );

  cover_adapter_handshake_next_timeout: cover property (
      response_timeout && since_last != '1 &&
        timeout_state != state_of(closed_sub)
  );

  cover_adapter_handshake_response_timed_out: cover property (
    response_timeout && may_time_out == '0);

  cover_adapter_handshake_timeout_kept_in: cover property (
      response_timeout && !open_long && !closed_long
  );

  cover_adapter_handshake_timeout_closed: cover property (
      response_timeout && !open_long && closed_long
  );

  cover_adapter_handshake_timeout_after_stall: cover property (
      rx_own_stall ##[1:$] response_timeout
  );

  // Remote has answered the local Active request but never sends its own.
  // The time runs from the local request, and a Stall of the remote request or
  // of its response restarts it. A Stall that arrives after the response
  // belongs to no request.
  logic their_request_missing;
  logic [AGE_WIDTH-1:0] missing_age;
  wire rx_active_stall = rx_message && rx_stall && rx_sub == SUB_ACTIVE &&
    (msgcode(rx_packet) == CODE_ADAPTER0_REQ ||
     msgcode(rx_packet) == CODE_ADAPTER0_RSP && ours_waits);

  // Request from before a Retrain isn't missing after it, as the remote
  // doesn't have to repeat it. In Active a request also counts if
  // `pl_inband_pres` is already low, as the timer only depends on whether it
  // arrived.
  wire their_request = rx_req_active ||
    rx_req && rx_sub == SUB_ACTIVE && rdi_active;
  logic seen_here;
  wire their_request_seen = their_request_counts || seen_here;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      seen_here <= 1'b0;
    end else begin
      seen_here <= rdi_active && !fdi_active &&
        (their_request_seen || their_request);
    end
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) their_request_missing <= 1'b0;
    else if (round_ends || fdi_active) their_request_missing <= 1'b0;

    // Request that was in flight as RDI left Active doesn't start the wait
    else if (tx_req && tx_sub == SUB_ACTIVE) begin
      their_request_missing <= rdi_active && !from_before &&
        !their_request_seen && !their_request;
    end else if (their_request) their_request_missing <= 1'b0;
  end
  logic [TAKEN-1:0] active_stall_ago;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) active_stall_ago <= '0;
    else if (!their_request_missing) active_stall_ago <= '0;
    else active_stall_ago <= TAKEN'({active_stall_ago, rx_active_stall});
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) missing_age <= '0;
    else if (!their_request_missing) missing_age <= '0;
    else if (active_stall_ago[TAKEN-1] && missing_age > AGE_WIDTH'(TAKEN)) begin
      missing_age <= AGE_WIDTH'(TAKEN);
    end else if (missing_age != '1) missing_age <= missing_age + 1'b1;
  end

  // End of the wait also takes some cycles to reach the timer
  logic [TAKEN-1:0] missing_ago;
  logic [AGE_WIDTH-1:0] missed_age;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {missing_ago, missed_age} <= '0;
    end else begin
      missing_ago <= TAKEN'({missing_ago, their_request_missing});
      if (their_request_missing) begin
        missed_age <= missing_age == '1 ? missing_age : missing_age + 1'b1;
      end else if (missed_age != '1) missed_age <= missed_age + 1'b1;
    end
  end
  wire missing_long = their_request_missing &&
    missing_age >= timeout_cycles;
  wire missed_long = missing_ago != '0 && missed_age >= timeout_cycles;
  wire active_timeout = timeout_valid && timeout_code == TIMEOUT_ACTIVE;

  assert_adapter_handshake_active_timeout_not_early: assert property (
      active_timeout && timeout_steady |-> timeout_cycles != '0 &&
        (missing_long || missed_long)
  );

  // "The timer only increments while RDI is in Active state", and no other pin
  // stops it. A timeout that was reported counts here too.
  logic active_given;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      active_given <= 1'b0;
    end else begin
      active_given <= their_request_missing && !active_stall_ago[TAKEN-1] &&
        (active_given || active_timeout);
    end
  end

  assert_adapter_handshake_active_timeout_comes: assert property (
      their_request_missing && !open_q && !going_down && rdi_active &&
      timeout_steady && long_enough && !rx_active_stall &&
      active_stall_ago == '0 && missing_age >= latest |->
        timeout_valid || reported || active_given
  );

  // Definition of the code requires that the remote did answer, "even
  // though it received an Active Response". Only the first report is logged.
  logic ours_answered;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) ours_answered <= 1'b0;
    else if (tx_req && tx_sub == SUB_ACTIVE) begin
      ours_answered <= 1'b0;
    end else begin
      ours_answered <= ours_answered ||
        answered && open_sub == SUB_ACTIVE;
    end
  end

  assert_adapter_handshake_active_timeout_answered: assert property (
      active_timeout && !reported |-> ours_answered
  );

  cover_adapter_handshake_active_timeout_taken_back: cover property (
      their_request_missing && !open_q && rdi_active && timeout_steady &&
      long_enough && missing_age >= latest && !active_timeout
  );

  cover_adapter_handshake_active_timeout_absent: cover property (
      active_timeout && !inband_pres
  );

  // Remote has sent its request, `pl_inband_pres` falls, and RDI stays in
  // Active for longer than the timeout. No message was missing, so there is no
  // timeout.
  logic [AGE_WIDTH-1:0] absent_age;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) absent_age <= '0;
    else if (!rdi_active || fdi_active || inband_pres || open_q ||
             !asked_this_round || !their_request_seen) absent_age <= '0;
    else if (absent_age != '1) absent_age <= absent_age + 1'b1;
  end

  cover_adapter_handshake_absent_after_request: cover property (
      timeout_steady && long_enough && absent_age > latest
  );

  cover_adapter_handshake_active_late_stall: cover property (
      their_request_missing && !open_q && rx_message && rx_stall &&
        msgcode(rx_packet) == CODE_ADAPTER0_RSP && rx_sub == SUB_ACTIVE
  );

  cover_adapter_handshake_active_timeout_after_stall: cover property (
      their_request_missing && rx_active_stall ##[1:$] active_timeout
  );

  assert_adapter_handshake_active_timeout_state: assert property (
      active_timeout |-> timeout_state == STATE_ACTIVE
  );

  cover_adapter_handshake_active_timeout: cover property (active_timeout);

  // After the agreement on LinkReset or Disabled no side answers an Active
  // request, and FDI and RDI can follow later. No timer of the bring-up may
  // turn this into LinkError, neither that of the exchange nor that of the
  // local or the remote request.
  //
  // Adapter has its own response before the last word is on the pins, so
  // there is no tolerance for it. The response of the remote takes PIN_DELAY
  // clocks from the pins to the link manager.
  localparam int PIN_DELAY = verif_cfg_pkg::PIN_DELAY;
  logic [PIN_DELAY-1:0] heard_ago;
  logic we_answered_q, they_answered_q;
  wire our_answer_out = tx_rsp && goes_down(tx_sub);
  wire their_answer_in = heard_ago[PIN_DELAY-1];
  wire we_answered = we_answered_q || our_answer_out;
  wire they_answered = they_answered_q || their_answer_in;
  wire down_known = we_answered || they_answered || fdi_down_or_error;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {heard_ago, we_answered_q, they_answered_q} <= '0;
    end else begin
      heard_ago <= {PIN_DELAY{rdi_up}} &
        PIN_DELAY'({heard_ago, answered && goes_down(open_sub)});
      we_answered_q <= rdi_up && we_answered;
      they_answered_q <= rdi_up && they_answered;
    end
  end
  wire timeout_for_active = active_timeout ||
    response_timeout && timeout_state == STATE_ACTIVE ||
    timeout_valid && timeout_code == TIMEOUT_EXCHANGE;

  assert_adapter_handshake_no_active_timeout_after_answer: assert property (
      we_answered || fdi_down_or_error |-> !timeout_for_active
  );

  assert_adapter_handshake_no_active_timeout_down: assert property (
      they_answered |-> !timeout_for_active
  );

  cover_adapter_handshake_answer_in_exchange: cover property (
      our_answer_out && rdi_active && their_request_missing
  );

  cover_adapter_handshake_agreed_long: cover property (
      (down_known && rdi_active && !fdi_down_or_error) [*TAKEN]
  );

  // Local request for LinkReset still needs its answer there, so it does time
  // out. The remote has taken FDI down, and the timeout isn't a very short one.
  cover_adapter_handshake_down_timeout: cover property (
      (tx_req && tx_sub == SUB_LINKRESET && rdi_active && !fdi_is_down) ##1
      (open_q && rdi_active && timeout_steady && long_enough) [*1:$] ##0
      (fdi_is_down && down_known && $rose(response_timeout) &&
       timeout_state == STATE_LINKRESET)
  );

endmodule
