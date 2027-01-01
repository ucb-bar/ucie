// Checks one register request of software in the mailbox, from the mailbox to
// the remote and back. The mailbox can report a timeout while the request is
// still queued without a credit, or while its answer is still to come. The next
// request can then meet both, and has to end with its own answer.

module mailbox_request_props
  import sideband_packet_pkg::*;
#(
  // Most cycles from the pins to the mailbox. A packet passes one flop at the
  // port, the two entries after the queue and the flop of the mailbox, and the
  // answer waits a cycle for the registers. The rest is margin.
  parameter int TAKEN = 8,

  // Answer or a Stall is complete within two clocks after its last word was
  // on the pins, and the mailbox stores it one clock later
  parameter int SEEN = 3,

  // Stall counts once it is received, which is after the queue. A Stall that
  // is complete this many clocks before the timeout always counts.
  parameter int STALL_BEFORE = 4,

  // Until here the end of the earlier time can still be shown, as that takes
  // three clocks itself
  parameter int STALL_SEEN = STALL_BEFORE + 2,

  // Most clocks in which an access could be sent and `lp_cfg` has been idle for
  // at least two clocks, until the access starts. A choice of this checker,
  // with margin for the work of the Adapter between two packets.
  parameter int GO_WITHIN = 64
) (
  input logic clk,
  input logic rst,

  // Stands for the 8 ms of the spec, and 0 means no timeout
  input logic [23:0] timeout_cycles,

  // Timeout setting hasn't changed recently
  input logic timeout_steady,

  // This many consecutive timeouts are an error
  input logic [3:0] threshold,

  // RDI is in Active or Retrain, and `pl_inband_pres` is high. A request for
  // LinkError by the Adapter ends nothing, only the state of RDI does.
  input logic link_up,

  // The Adapter requests LinkError. From then on no new request is sent.
  input logic asks_linkerror,

  // Without Retrain, in which no request can be sent
  input logic rdi_active,
  input logic exchange_done,

  // End-to-end credit is certainly available
  input logic credit_left,

  // lp_cfg has to wait, for an RDI credit or the wake
  input logic held_up,

  // RDI is in Active or Retrain, regardless of anything else
  input logic rdi_up,

  // RDI is in LinkReset, Disabled or LinkError
  input logic link_gone,
  input logic in_reset,

  // Too many consecutive timeouts, about to be reported to software
  input logic reported,

  // Count of the mailbox for them
  input logic [3:0] counted,

  // Software resets the Link. That also resets the side that requested it, so
  // the request has ended there too.
  input logic forgets,

  // Trigger of software is set, and the mailbox accepts it
  input logic trigger,
  input logic takes,
  input logic [4:0] take_opcode,
  input logic [7:0] take_enables,
  input logic [23:0] take_address,
  input logic [63:0] take_data,

  // Mailbox has its answer, which may be a timeout
  input logic end_valid,
  input logic end_ready,
  input logic [1:0] end_status,
  input logic [63:0] end_data,
  input logic [63:0] end_header,
  input logic end_header_valid,

  // First word of any packet is on `lp_cfg`, and the first word of a
  // register request
  input logic tx_begins,
  input logic tx_starts,
  input logic tx_done,
  input packet_t tx_packet,

  // First word of a packet is on pl_cfg
  input logic rx_starts,
  input logic rx_good,
  input packet_t rx_packet,

  // Arbitrary values that never change. A rule for the request with these byte
  // enables holds for every request, as the block doesn't use their value. In a
  // short request only the lower four count.
  input logic [7:0] watched_enables,
  input logic [4:0] tracked_tag,

  // Tracking begins once, in any cycle in which this is high and no request
  // with these byte enables is between the mailbox and `lp_cfg`. The tracked
  // request may therefore be the first of its kind or have any number of them
  // before it.
  input logic watch_begins,
  input logic alike_inside
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam logic [1:0] MAILBOX_ABORT = 2'b00, MAILBOX_UNSUPPORTED = 2'b01,
    MAILBOX_SUCCESS = 2'b11;
  wire ends = end_valid && end_ready;
  wire leaves = tx_done && (is_request(opcode(tx_packet)) ||
                            is_dms(opcode(tx_packet)));

  ///////////////////////////
  // One request at a time //
  ///////////////////////////
  logic busy;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) busy <= 1'b0;
    else busy <= takes || busy && !ends && !forgets;
  end

  assert_mailbox_request_one_at_a_time: assert property (takes |-> !busy || ends);

  assert_mailbox_request_end_requested: assert property (end_valid |-> busy);

  // Software polls the trigger bit, which only an answer clears
  assert_mailbox_request_end_held: assert property (
      end_valid && !end_ready && !forgets |=> forgets || end_valid &&
        $stable({end_status, end_data, end_header_valid, end_header})
  );

  //////////////////
  // Request path //
  //////////////////
  // A second request with the same enables can't be distinguished from the
  // first, so tracking ends then. It may have begun after the first one
  // instead.
  logic watch_off_q;
  wire watch_off = watch_off_q && !(watch_begins && !alike_inside);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) watch_off_q <= 1'b1;
    else watch_off_q <= watch_off;
  end
  logic taken, shared, left;
  packet_t taken_packet, mine;
  logic [63:0] my_header;
  logic [4:0] my_tag;
  assign taken_packet = packet_t'({take_data, 8'b0, take_address, 10'b0,
    take_enables, 9'b0, take_opcode});
  function automatic logic looks_alike(logic [7:0] enables);
    return enables[3:0] == watched_enables[3:0];
  endfunction
  wire takes_mine = takes && looks_alike(take_enables) && !watch_off;
  wire leaves_mine = leaves && looks_alike(byte_enables(tx_packet)) &&
    !watch_off;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {taken, shared, left, mine, my_tag, my_header} <= '0;
    end else begin
      taken <= taken || takes_mine;
      shared <= shared || taken && takes_mine;
      left <= left || leaves_mine;
      if (takes_mine && !taken) mine <= taken_packet;
      if (leaves_mine && !left) begin
        {my_tag, my_header} <= {tag(tx_packet), tx_packet[63:0]};
      end
    end
  end

  // Its tag is arbitrary too, so after the request was sent it is only tracked
  // if it has that tag
  wire watching = taken && !shared && (!left || my_tag == tracked_tag);

  // Software may write any value there. Anything other than a register request
  // stays on this die and gets UR.
  function automatic logic can_leave(packet_t p);
    return is_request(opcode(p));
  endfunction

  // It is sent with 0 in its reserved bits, whatever software wrote there
  serial_t meant;
  assign meant = without_reserved(mine[SERIAL_BITS-1:0]);

  assert_mailbox_request_only_legal_requests_sent: assert property (
      leaves_mine && watching |-> can_leave(mine)
  );

  // During the link reset of software no request starts except one that the
  // mailbox accepted before
  logic before_reset, starts_stopped;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {before_reset, starts_stopped} <= '0;
    end else begin
      before_reset <= before_reset || !forgets && (taken || takes_mine);
      if (tx_starts) starts_stopped <= forgets && !before_reset;
    end
  end

  assert_mailbox_request_reset_no_request: assert property (
      leaves_mine && watching |-> !starts_stopped
  );

  cover_mailbox_request_reset_request: cover property (
      leaves_mine && watching && forgets
  );

  // After its first word the rest follows without a gap, whatever RDI does
  // meanwhile. The time for its answer starts only after that.
  localparam int WORDS_NO_DATA = 2, WORDS_DATA = 4;

  assert_mailbox_request_leaves_whole: assert property (
      tx_starts && !has_data(opcode(tx_packet)) |->
        ##(WORDS_NO_DATA - 1) leaves
  );

  assert_mailbox_request_leaves_whole_data: assert property (
      tx_starts && has_data(opcode(tx_packet)) |-> ##(WORDS_DATA - 1) leaves
  );

  // RDI leaves Active before the last word is sent
  cover_mailbox_request_leaves_in_retrain: cover property (
      tx_starts && rdi_active ##[1:WORDS_DATA-1] leaves && !rdi_active && rdi_up
  );

  cover_mailbox_request_leaves_as_rdi_goes: cover property (
      tx_starts && rdi_active ##[1:WORDS_DATA-1] leaves && !rdi_up
  );

  // Each request is sent at most once, as software wrote it, however late that
  // is
  assert_mailbox_request_sent_only_if_software_wrote_it: assert property (leaves_mine |-> taken);

  assert_mailbox_request_sent_at_most_once: assert property (leaves_mine && watching |-> !left);

  // Its first word is sent after the clock in which the mailbox accepted it. A
  // packet that has started by then is therefore an older one.
  assert_mailbox_request_starts_later: assert property (
      tx_starts && looks_alike(byte_enables(tx_packet)) && !watch_off |->
        taken
  );

  assert_mailbox_request_header_sent_unchanged: assert property (
      leaves_mine && watching |-> opcode(tx_packet) == opcode(meant) &&
        address(tx_packet) == address(meant) &&
        byte_enables(tx_packet) == byte_enables(meant)
  );

  assert_mailbox_request_data_sent_unchanged: assert property (
      leaves_mine && watching && has_data(opcode(mine)) |->
        data(tx_packet) == (has_data_32(opcode(mine)) ?
          serial_t'(data(mine)[SHORT_DATA_BITS-1:0]) : data(mine))
  );

  // Mailbox accesses only the registers of the remote. "dstid[1:0] is
  // Reserved", so that is 0 as well.
  assert_mailbox_request_addressed_to_remote_registers: assert property (
      leaves |-> srcid(tx_packet) == ID_ADAPTER &&
        dstid(tx_packet) == ID_REMOTE_REQUEST
  );

  assert_mailbox_request_reserved_bits_low: assert property (
      leaves |-> !poison(tx_packet) && tx_packet[SERIAL_BITS-1:0] ==
        without_reserved(tx_packet[SERIAL_BITS-1:0])
  );

  // "Tag is a 5-bit field generated by the requester, and it must be unique for
  // all outstanding requests that require a completion." A request that has
  // timed out here is still outstanding, as "The extra credits allow additional
  // debug-related register access requests in case of register access
  // timeouts". Its tag stays in use until a completion closes it or the Link
  // ends.
  //
  // Link reset of software alone ends nothing here, as the remote doesn't
  // receive that bit. A completion that starts before the last word of the
  // request was sent doesn't belong to it.
  //
  // Request that started before the RESET belongs to the old Link, whatever
  // state it started in and even if its last word is sent in RESET. The credits
  // "are initialized to 4 on Domain Reset exit OR whenever RDI transitions from
  // Reset to Active", so nothing of the old Link is outstanding in the new one.
  wire rx_answer = rx_good && is_completion(opcode(rx_packet));
  wire rx_closes = rx_answer && closes_tag(rx_packet);
  wire tag_starts = tx_starts && tag(tx_packet) == tracked_tag;
  logic cut_off;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) cut_off <= 1'b0;
    else cut_off <= link_gone || cut_off && !tx_begins;
  end
  wire goes_out = leaves && !cut_off && !link_gone;
  logic tag_open, after_open;
  wire tag_ends = rx_closes && after_open && tag(rx_packet) == tracked_tag;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {tag_open, after_open} <= '0;
    end else begin
      if (rx_starts) after_open <= tag_open;
      tag_open <= !link_gone && (tag_open && !tag_ends ||
        goes_out && tag(tx_packet) == tracked_tag);
    end
  end

  assert_mailbox_request_tag_unique: assert property (tag_starts |-> !tag_open);

  // Request was cut off, and then the same tag is sent in the next Link
  logic was_cut;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) was_cut <= 1'b0;
    else if (leaves && tag(tx_packet) == tracked_tag) was_cut <= !goes_out;
  end

  cover_mailbox_request_tag_after_cut: cover property (
      was_cut && goes_out && tag(tx_packet) == tracked_tag
  );

  // The same for all tags at once
  localparam int TAGS = 32;
  logic [TAGS-1:0] open_tags, open_as_it_began, tag_sets, tag_clears;
  logic [4:0] last_tag;
  logic a_tag_left;
  always_comb begin
    tag_sets = '0;
    tag_clears = '0;
    if (goes_out) tag_sets[tag(tx_packet)] = 1'b1;
    if (rx_closes) begin
      tag_clears[tag(rx_packet)] = open_as_it_began[tag(rx_packet)];
    end
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {open_tags, open_as_it_began, last_tag, a_tag_left} <= '0;
    end else begin
      if (rx_starts) open_as_it_began <= open_tags;
      open_tags <= link_gone ? '0 : open_tags & ~tag_clears | tag_sets;
      if (leaves) {a_tag_left, last_tag} <= {1'b1, tag(tx_packet)};
    end
  end
  wire [4:0] next_in_turn = last_tag + 1'b1;

  // With an end-to-end credit, an RDI credit and a free tag an access is sent
  // and doesn't run into its timeout. An earlier access that ended while it
  // waited can still be sent first, and the later one is then no longer
  // tracked.
  //
  // Completion passes a request, as otherwise each die could wait forever for
  // the other with requests ahead of the completions. A remote that keeps
  // sending requests can therefore delay an access until its timeout.
  //
  // Clocks with a packet on `lp_cfg` don't count. The idle clocks add up, and a
  // passing packet doesn't reset them. An access that a returned credit has
  // just made possible takes a clock to start, and that clock can belong to a
  // packet with priority, so an idle clock counts only after another idle one.
  //
  // With all RDI credits used, the local refusals of power requests can take
  // each returned credit, and the access then also waits until its timeout.
  // Other rules limit what passes, assert_remote_requests_start_requested the
  // completions and assert_message_pause_message_starts_only_if_pending the
  // messages. An access that has timed out waits only for software.
  localparam int GO_WIDTH = $clog2(GO_WITHIN + 1);
  wire can_go = link_up && !asks_linkerror && rdi_active && exchange_done &&
    credit_left && !held_up && !(&open_tags);
  logic lp_cfg_busy_q;
  wire lp_cfg_busy = lp_cfg_busy_q || tx_begins;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) lp_cfg_busy_q <= 1'b0;
    else lp_cfg_busy_q <= lp_cfg_busy && !tx_done;
  end
  wire answer_begins = tx_begins && is_completion(opcode(tx_packet));
  logic to_go, may_begin_q;
  logic [GO_WIDTH-1:0] go_age;
  wire may_begin = to_go && can_go && !lp_cfg_busy;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {to_go, may_begin_q, go_age} <= '0;
    end else begin
      to_go <= !forgets && (takes ? is_request(take_opcode) :
        to_go && !end_valid && !tx_starts);
      may_begin_q <= may_begin;
      if (takes) go_age <= '0;
      else if (may_begin && may_begin_q && go_age != '1) begin
        go_age <= go_age + 1'b1;
      end
    end
  end

  assert_mailbox_request_goes_out: assert property (
      to_go |-> go_age < GO_WIDTH'(GO_WITHIN)
  );

  cover_mailbox_request_passed_twice: cover property (
      (to_go && can_go) throughout (answer_begins ##[1:$] answer_begins)
  );

  // Also in a Link after another one that lost credits
  logic lost_one, new_link_after;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {lost_one, new_link_after} <= '0;
    end else begin
      lost_one <= lost_one || |open_tags && link_gone;
      new_link_after <= new_link_after || lost_one && rdi_active;
    end
  end

  cover_mailbox_request_goes_out_after_loss: cover property (new_link_after && tx_starts);

  // Next tag in order is still in use, so another one is sent
  cover_mailbox_request_tag_passed_over: cover property (
      tx_starts && a_tag_left && open_tags[next_in_turn] &&
        tag(tx_packet) != next_in_turn
  );

  // Request has timed out and has ended for software, and then its
  // completion frees the tag for a new one
  cover_mailbox_request_tag_freed_late: cover property (
      tag_open && !busy && !link_gone ##1 tag_ends && !busy ##[1:$] tag_starts
  );

  // All tags are in use, and software has one more request
  cover_mailbox_request_tags_all_open: cover property (&open_tags && busy);

  /////////////////////
  // Completion path //
  /////////////////////
  logic waits, answered_q;
  packet_t answer_q;
  wire waits_now = waits && watching;

  // Completion that starts before the last word of the request was sent is no
  // answer to it, whatever its tag is
  logic after_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) after_q <= 1'b0;
    else if (rx_starts) after_q <= left;
  end

  // Only the first completion that closes the tag is the answer. Later ones
  // with that tag have no effect.
  //
  // Answer has to be complete while RDI is still up. "This bit
  // automatically clears when the write or read access triggered by this bit
  // being set, is complete on the sideband bus", and with RDI down there is no
  // bus. An answer that ends later doesn't count, also in the next Link.
  logic tag_closed_q, bus_lost;
  wire link_stands = rdi_up && !bus_lost;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) bus_lost <= 1'b0;
    else bus_lost <= bus_lost || !rdi_up && (left || leaves_mine);
  end
  wire my_answer = after_q && link_stands && !tag_closed_q && rx_answer &&
    tag(rx_packet) == my_tag;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) tag_closed_q <= 1'b0;
    else tag_closed_q <= tag_closed_q || my_answer && rx_closes;
  end

  cover_mailbox_request_too_early: cover property (
      rx_answer && !after_q && left && tag(rx_packet) == my_tag && waits_now
  );

  // Answer comes from the Adapter or the Physical Layer of the remote,
  // isn't poisoned, returns the byte enables and has one of the three defined
  // statuses. Its reserved bits may have any value, and so may its destination,
  // as "the Adapter must correlate the completions to original requests using
  // the Tag field regardless of dstid field". A failed one carries the header
  // of its request, or no data if the access timed out in the remote.
  //
  // Short request has only four byte enables, and only the data of a read can
  // be poisoned.
  function automatic logic is_short(opcode_t op);
    return op inside {OP_MEM_READ_32, OP_MEM_WRITE_32, OP_CFG_READ_32,
                      OP_CFG_WRITE_32};
  endfunction
  wire short_one = is_short(opcode(packet_t'(my_header)));
  wire [7:0] odd_enables = byte_enables(rx_packet) ^ my_header[21:14];
  wire well_addressed = odd_enables[3:0] == '0 &&
    (short_one || odd_enables[7:4] == '0) &&
    srcid(rx_packet) inside {ID_ADAPTER, ID_PHY};
  wire bad_data = poison(rx_packet) && has_data(opcode(rx_packet)) &&
    status(rx_packet) == STATUS_SUCCESS;
  wire clean_answer = well_addressed && !bad_data;
  wire carries_header = opcode(rx_packet) == OP_COMPLETION_64 &&
    data(rx_packet) == my_header;

  // Successful read returns its data in the requested length, and a write
  // returns none. Any other success is malformed.
  function automatic logic fits(opcode_t cpl, opcode_t req);
    return cpl == (has_data(req) ? OP_COMPLETION :
      is_short(req) ? OP_COMPLETION_32 : OP_COMPLETION_64);
  endfunction
  wire answers_mine = my_answer && clean_answer &&
    (status(rx_packet) == STATUS_SUCCESS &&
       fits(opcode(rx_packet), opcode(packet_t'(my_header))) ||
     status(rx_packet) == STATUS_ABORT && carries_header ||
     status(rx_packet) == STATUS_UNSUPPORTED &&
       (carries_header || opcode(rx_packet) == OP_COMPLETION));
  wire stalls_mine = my_answer && clean_answer &&
    status(rx_packet) == STATUS_STALL;

  // Any other completion from there that isn't a Stall is malformed. It has
  // closed the tag, so the access can only end as failed, at once or at its
  // timeout. A completion from any other source is ignored.
  wire closed_badly = tag_closed_q && !answered_q;
  wire answered = answered_q || answers_mine;
  packet_t answer;
  assign answer = answered_q ? answer_q : rx_packet;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {waits, answered_q, answer_q} <= '0;
    end else begin
      waits <= takes_mine || waits && !ends && !forgets;
      answered_q <= answered;
      if (!answered_q) answer_q <= rx_packet;
    end
  end

  // Time since the request was accepted, or since the last Stall that answered
  // it. The count of the block starts later, so it is never ahead of this one.
  localparam int AGE_WIDTH = $bits(timeout_cycles) + 1;
  logic [AGE_WIDTH-1:0] age;
  logic [SEEN-1:0] answered_ago;
  logic [STALL_SEEN-1:0] stall_ago;
  logic link_was_down;
  wire no_link = link_was_down || !link_up;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) {age, stall_ago, answered_ago, link_was_down} <= '0;
    else if (takes_mine) begin
      {age, stall_ago, answered_ago} <= '0;
      link_was_down <= !link_up;
    end else begin
      stall_ago <= STALL_SEEN'({stall_ago, stalls_mine});
      answered_ago <= SEEN'({answered_ago, answered});
      link_was_down <= no_link;
      if (stall_ago[STALL_SEEN-1] && age > AGE_WIDTH'(STALL_SEEN)) begin
        age <= AGE_WIDTH'(STALL_SEEN);
      end else if (age != '1) age <= age + 1'b1;
    end
  end
  wire time_is_up = timeout_cycles != '0 && age >= AGE_WIDTH'(timeout_cycles);

  // "All sideband requests that expect a response have an 8ms timeout". The
  // remote therefore has the full time from the last word of the request,
  // however long the sending took, as every timeout is "minus 0% and plus 50%".
  // This is the time since then, or since the last Stall.
  logic [AGE_WIDTH-1:0] left_age;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) left_age <= '0;
    else if (!left) left_age <= AGE_WIDTH'(leaves_mine);
    else if (stall_ago[STALL_SEEN-1] && left_age > AGE_WIDTH'(STALL_SEEN)) begin
      left_age <= AGE_WIDTH'(STALL_SEEN);
    end else if (left_age != '1) left_age <= left_age + 1'b1;
  end
  wire left_time_is_up = timeout_cycles != '0 &&
    left_age >= AGE_WIDTH'(timeout_cycles);

  // Access that the end of the Link cuts off isn't a timeout, also if the
  // time ends in the same clock or later
  logic rdi_up_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) rdi_up_q <= 1'b0;
    else rdi_up_q <= rdi_up;
  end
  wire link_ends = rdi_up_q && !rdi_up;

  // Access ends with its own answer, by a timeout, or with the Link. The
  // answer to an older one ends nothing, whatever its tag is. The registers can
  // accept the end late, so the state at its first offer counts.
  logic offered_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) offered_q <= 1'b0;
    else offered_q <= end_valid && !end_ready;
  end
  wire ends_mine = end_valid && !offered_q && waits_now;

  assert_mailbox_request_end_right: assert property (
      ends_mine && timeout_steady && can_leave(mine) |->
        answered || tag_closed_q || time_is_up || no_link
  );

  assert_mailbox_request_full_time: assert property (
      ends_mine && left && timeout_steady && !answered && !tag_closed_q &&
        !no_link |-> left_time_is_up
  );

  assert_mailbox_request_kept_here: assert property (
      ends_mine && !can_leave(mine) |->
        end_status == MAILBOX_UNSUPPORTED && !end_header_valid
  );

  // Only a clean answer gives a success, whatever else arrives
  assert_mailbox_request_success_needs_successful_resp: assert property (
      ends_mine && end_status == MAILBOX_SUCCESS |->
        answered && status(answer) == STATUS_SUCCESS
  );

  // Undefined status is an error, and so is an answer that doesn't fit its
  // request. An access with such an answer is never reported to software as
  // successful, whatever else arrives for its tag. It ends at its timeout at
  // the latest, and the timeout rule below has no exception for it.
  logic poisoned_q;
  wire poisoned = my_answer && well_addressed && bad_data;

  assert_mailbox_request_malformed_fails: assert property (
      ends_mine && closed_badly && !poisoned_q |->
        end_status != MAILBOX_SUCCESS
  );

  // Errors of the answer, one at a time
  packet_t bad;
  logic success_behind;
  wire closes_mine = my_answer && rx_closes;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {bad, success_behind} <= '0;
    end else begin
      if (closes_mine) bad <= rx_packet;
      success_behind <= success_behind || closed_badly && rx_answer &&
        tag(rx_packet) == my_tag && clean_answer &&
        status(rx_packet) == STATUS_SUCCESS &&
        fits(opcode(rx_packet), opcode(packet_t'(my_header)));
    end
  end
  wire bad_ends = ends_mine && closed_badly && !no_link;
  wire bad_enables = ((byte_enables(bad) ^ my_header[21:14]) &
    (short_one ? 8'h0F : 8'hFF)) != '0;

  cover_mailbox_request_bad_status: cover property (
      bad_ends && !bad_enables && !(status(bad) inside
        {STATUS_SUCCESS, STATUS_UNSUPPORTED, STATUS_ABORT})
  );

  cover_mailbox_request_bad_opcode: cover property (
      bad_ends && !bad_enables && !poison(bad) &&
        status(bad) == STATUS_SUCCESS
  );

  cover_mailbox_request_bad_enables: cover property (
      bad_ends && bad_enables && !poison(bad) &&
        status(bad) == STATUS_SUCCESS &&
        fits(opcode(bad), opcode(packet_t'(my_header)))
  );

  cover_mailbox_request_bad_header: cover property (
      bad_ends && !bad_enables && status(bad) == STATUS_ABORT &&
        opcode(bad) == OP_COMPLETION_64 && data(bad) != my_header
  );

  cover_mailbox_request_bad_then_good: cover property (bad_ends && success_behind);

  // Completion from a Management Port Gateway is no answer, and the next one
  // is
  logic passed_over;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      passed_over <= 1'b0;
    end else begin
      passed_over <= passed_over || my_answer && !rx_closes &&
        status(rx_packet) != STATUS_STALL;
    end
  end

  cover_mailbox_request_answer_passed_over: cover property (
      ends_mine && passed_over && answered && end_status == MAILBOX_SUCCESS
  );

  // Poisoned data isn't forwarded, and the read ends as failed
  always_ff @(posedge clk or posedge rst) begin
    if (rst) poisoned_q <= 1'b0;
    else poisoned_q <= poisoned_q || poisoned;
  end

  assert_mailbox_request_poisoned_reported_unsupported: assert property (
      ends_mine && poisoned_q && !answered && !time_is_up && timeout_steady &&
      !no_link |-> end_status == MAILBOX_UNSUPPORTED && end_data == '0 &&
        !end_header_valid
  );

  cover_mailbox_request_poisoned_ends: cover property (
      ends_mine && poisoned_q && !answered && !time_is_up && !no_link
  );

  assert_mailbox_request_read_data: assert property (
      ends_mine && end_status == MAILBOX_SUCCESS && !has_data(opcode(mine)) |->
        end_data[SHORT_DATA_BITS-1:0] == data(answer)[SHORT_DATA_BITS-1:0] &&
        (has_data_32(opcode(answer)) || end_data == data(answer))
  );

  // Failed answer includes its header, unless the access timed out in the
  // remote. An end without a header and without such an answer is therefore a
  // local timeout. Consecutive ones count, and the one that reaches the
  // threshold is reported as an abort.
  localparam int STREAK_WIDTH = 5;
  logic takes_legal, went_down, started_since, bare_since;
  logic [TAKEN-1:0] active_ago, held_ago;
  wire end_now = end_valid && !offered_q;
  wire end_answered = end_status == MAILBOX_SUCCESS || end_header_valid;
  wire end_unanswered = end_now && !end_answered && takes_legal;
  wire bare_answer = rx_answer && (bad_data || !has_data(opcode(rx_packet)) &&
    status(rx_packet) != STATUS_STALL && status(rx_packet) != STATUS_SUCCESS);
  wire end_timeout = end_unanswered && !went_down && link_up && !bare_since;

  // Request that was never sent counts too, as a dead remote returns no
  // credit. If it only waited for the end of a Retrain, the remote wasn't
  // accessed, so it doesn't change the count. The same applies if the Adapter
  // held it back because it requests LinkError. The request that is sent can be
  // an older one.
  wire surely_counts = (&active_ago && rdi_active && held_ago == '0 &&
    !asks_linkerror) || ends_mine && left;
  wire surely_not = active_ago == '0 && !rdi_active &&
    !started_since && !tx_starts;

  // Link reset of software cancels the request, but one that was sent stays
  // open in the remote. If it times out, it counts like any other. One of which
  // nothing was sent doesn't count while the reset is high.
  logic canceled;
  logic out_began, out_left, out_after, out_answered, canceled_up_q;
  logic out_closed;
  logic [63:0] out_header;
  packet_t out_taken;
  logic [SEEN-1:0] out_ends_ago;
  logic [STALL_SEEN-1:0] out_stall_ago;

  // Time until it is sent, and the time for its answer, as for the tracked
  // request above
  logic [AGE_WIDTH-1:0] out_age, out_left_age;
  logic out_sending;

  // As it will be sent, with 0 in its reserved bits
  packet_t taken_meant;
  assign taken_meant = {taken_packet[PACKET_BITS-1:SERIAL_BITS],
    without_reserved(taken_packet[SERIAL_BITS-1:0])};

  // All fields that distinguish one request from another when it is sent. The
  // first word has only the lower part.
  typedef struct packed {
    logic [23:0] address;
    logic [3:0] enables;
    opcode_t op;
  } looks_t;
  localparam int FIRST_LOOKS = $bits(opcode_t) + 4;
  function automatic looks_t looks(packet_t p);
    logic [7:0] enables;
    enables = byte_enables(p);
    return {address(p), enables[3:0], opcode(p)};
  endfunction
  logic old_on_wire;
  wire out_fits = leaves && !old_on_wire &&
    looks(tx_packet) == looks(out_taken);

  // Software can cancel or lose several requests in a row while they wait
  // inside. A few older ones can therefore still be in flight, with the latest
  // first here. They are sent in the order in which they arrived. If there are
  // more than fit here, a request that is sent can be any of them.
  localparam int OLDER = 4;
  logic [OLDER-1:0] older_there, older_same, older_starts, older_left;
  looks_t [OLDER-1:0] older;
  logic older_lost, in_reset_q, out_there;
  always_comb begin
    for (int i = 0; i < OLDER; i++) begin
      older_same[i] = older_there[i] && older[i] == looks(out_taken);
      older_starts[i] = older_there[i] && older[i][FIRST_LOOKS-1:0] ==
        {tx_packet[17:14], opcode(tx_packet)};
    end

    // Those after the oldest one that it can be, or all if it matches none
    older_left = older_there;
    if (leaves) begin
      older_left = '0;
      for (int i = 0; i < OLDER; i++) begin
        if (older_there[i] && older[i] == looks(tx_packet)) begin
          older_left = older_there & ((OLDER'(1) << i) - 1'b1);
        end
      end
    end
  end

  // "The requester uses this to associate the completion with the original
  // request", and "Receiving a completion with Stall encoding must reset the
  // timeout at the requester". An answer or a Stall therefore belongs to this
  // request only if the packet with its tag certainly was this one. As the
  // latest request it is sent last. Until then its time may or may not be over,
  // whatever arrives.
  logic may_have_left, in_doubt;
  wire older_may_leave = older_lost || older_same != '0;
  wire out_leaves = out_fits && !older_may_leave;
  wire out_unsure = !out_left && (older_may_leave || may_have_left);
  wire out_starts = tx_starts && !older_lost && older_starts == '0;

  // It has certainly been sent only if none of the sent packets can have been
  // an older one
  wire out_stays = is_request(opcode(out_taken)) && out_there &&
    !(out_left || out_leaves);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) {old_on_wire, may_have_left, in_doubt} <= '0;
    else if (takes) begin
      old_on_wire <= lp_cfg_busy && !tx_done;
      {may_have_left, in_doubt} <= '0;
    end else begin
      old_on_wire <= old_on_wire && !tx_done;
      may_have_left <= out_fits && older_may_leave ||
        may_have_left && !out_starts && !out_leaves;
      in_doubt <= in_doubt || out_fits && older_may_leave;
    end
  end

  // No request of the old Link remains when a new one trains
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {older_there, older, older_lost, in_reset_q, out_there} <= '0;
    end else begin
      in_reset_q <= in_reset;
      out_there <= out_there || takes;
      if (in_reset_q && !in_reset) {older_there, older_lost} <= '0;
      else if (takes && out_stays) begin
        older <= {older[OLDER-2:0], looks(out_taken)};
        older_there <= {older_left[OLDER-2:0], 1'b1};
        older_lost <= older_lost || older_left[OLDER-1];
      end else begin
        older_there <= older_left;
      end
    end
  end

  // Here too only the first completion that closes the tag is the answer, and
  // if it is malformed the timeout can follow it
  wire packet_t out_packet = packet_t'(out_header);
  wire [7:0] out_differs = byte_enables(rx_packet) ^ byte_enables(out_packet);
  wire out_heard = out_after && !out_closed && rx_answer &&
    tag(rx_packet) == tag(out_packet);
  wire out_answer = out_heard && !bad_data && out_differs[3:0] == '0 &&
    (is_short(opcode(out_packet)) || out_differs[7:4] == '0) &&
    srcid(rx_packet) inside {ID_ADAPTER, ID_PHY};
  wire out_stalled = out_answer && status(rx_packet) == STATUS_STALL;
  wire out_refused = status(rx_packet) inside {STATUS_ABORT,
    STATUS_UNSUPPORTED} && (opcode(rx_packet) == OP_COMPLETION_64 &&
    data(rx_packet) == out_header || opcode(rx_packet) == OP_COMPLETION &&
    status(rx_packet) == STATUS_UNSUPPORTED);
  wire out_ends = out_answer &&
    (status(rx_packet) == STATUS_SUCCESS &&
       fits(opcode(rx_packet), opcode(out_packet)) || out_refused);

  // Once it is sent only the time from then on counts. While its words are
  // being sent it can't time out, however short the time is.
  wire out_over = timeout_cycles != '0 && (out_left ?
    out_left_age >= AGE_WIDTH'(timeout_cycles) :
    !out_sending && out_age >= AGE_WIDTH'(timeout_cycles));

  // Once the Link has ended the request can't time out any more. The same
  // applies to a request that the Adapter holds back.
  logic out_cut_q, out_was_over;
  wire out_cut = out_cut_q || link_ends;
  wire out_held = asks_linkerror && !out_began && !tx_starts && !out_left;
  wire out_timed = out_over && (!out_cut && !out_held || out_was_over);
  wire canceled_due = canceled && !out_answered &&
    (out_began || !forgets) && out_timed;

  // Time can also have ended just before, without the end being shown.
  // Software can change the timeout at any time.
  logic time_up_q;
  wire time_up = time_up_q || out_timed;
  wire time_anew = out_leaves && !out_left || out_stall_ago[STALL_SEEN-1];
  wire cancels = forgets && busy && !ends;
  wire cancels_late = cancels && time_up;
  wire canceled_up = canceled_due || cancels_late;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {canceled, out_began, out_left, out_after, out_answered} <= '0;
      out_closed <= 1'b0;
      {canceled_up_q, time_up_q, out_cut_q, out_was_over} <= '0;
      {out_taken, out_header, out_stall_ago, out_ends_ago, out_age} <= '0;
      {out_left_age, out_sending} <= '0;
    end else begin
      time_up_q <= busy && !takes && (out_timed || time_up_q && !time_anew);
      out_cut_q <= !takes && out_cut;
      out_was_over <= !takes && (out_timed || out_was_over && !time_anew);
      canceled_up_q <= !takes && (canceled_up_q || canceled_up);
      if (rx_starts || takes) out_after <= out_left && !takes;
      if (takes) begin
        out_taken <= taken_meant;
        {canceled, out_began, out_left, out_answered, out_closed} <= '0;
        {out_stall_ago, out_ends_ago, out_age} <= '0;
        {out_left_age, out_sending} <= '0;
      end else begin
        canceled <= canceled || cancels;
        out_began <= out_began || tx_starts;
        out_closed <= out_closed || out_heard && rx_closes;
        out_left <= out_left || out_leaves;
        out_sending <= !leaves && (out_sending || out_starts);
        if (out_leaves && !out_left) out_header <= tx_packet[63:0];

        // Answer or a Stall counts once the mailbox has stored it, and
        // software can shorten the time in between
        out_ends_ago <= SEEN'({out_ends_ago, out_ends});
        out_answered <= out_answered || out_ends_ago[SEEN-1];
        out_stall_ago <= STALL_SEEN'({out_stall_ago, out_stalled});
        if (out_age != '1) out_age <= out_age + 1'b1;
        if (!out_left) out_left_age <= AGE_WIDTH'(out_leaves);
        else if (out_stall_ago[STALL_SEEN-1] &&
                 out_left_age > AGE_WIDTH'(STALL_SEEN)) begin
          out_left_age <= AGE_WIDTH'(STALL_SEEN);
        end else if (out_left_age != '1) out_left_age <= out_left_age + 1'b1;
      end
    end
  end

  // Without its Link a request can end by the timeout or by the end of the
  // Link, so the count is between two numbers
  logic [STREAK_WIDTH-1:0] at_least, at_most;

  // Whether the timeout of a request in doubt was counted isn't visible from
  // outside, so the count of the mailbox decides it when the access has ended
  wire may_count = end_unanswered && !(end_timeout && surely_not) ||
    takes && canceled_up_q;
  logic settles_most;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {at_least, at_most, takes_legal, went_down} <= '0;
      {started_since, bare_since, active_ago, held_ago} <= '0;
      settles_most <= 1'b0;
    end else begin
      if (takes) takes_legal <= can_leave(taken_packet);
      went_down <= !link_up || went_down && !takes;
      started_since <= tx_starts || started_since && !takes;
      bare_since <= bare_answer || bare_since && !takes;
      active_ago <= TAKEN'({active_ago, rdi_active});
      held_ago <= TAKEN'({held_ago, asks_linkerror});
      if (end_timeout) begin
        if (surely_counts && at_least != '1) at_least <= at_least + 1'b1;
      end else if (end_now || forgets || !link_up) at_least <= '0;
      settles_most <= may_count && in_doubt && at_most != '1;
      if (settles_most) begin
        if (at_most > STREAK_WIDTH'(counted)) at_most <= at_most - 1'b1;
      end else if (may_count) begin
        if (at_most != '1) at_most <= at_most + 1'b1;
      end else if (end_now && end_answered) at_most <= '0;
    end
  end

  assert_mailbox_request_count_settles_within_limit: assert property (
      settles_most |-> STREAK_WIDTH'(counted) <= at_most
  );

  // Counts stop at their largest value, so one more than that needs another
  // bit. The threshold has fewer bits and is below it.
  localparam int NEXT_WIDTH = STREAK_WIDTH + 1;
  wire [NEXT_WIDTH-1:0] next_least = NEXT_WIDTH'(at_least) + 1'b1;
  wire [NEXT_WIDTH-1:0] next_most = NEXT_WIDTH'(at_most) + 1'b1;

  // Threshold of 0 isn't defined, and one that has just changed counts later
  wire [NEXT_WIDTH-1:0] limit = NEXT_WIDTH'(threshold);
  localparam int NEW_LIMIT_TAKEN = 8;
  localparam int LIMIT_WIDTH = $clog2(NEW_LIMIT_TAKEN + 1);
  logic [LIMIT_WIDTH-1:0] same_limit_for;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) same_limit_for <= '0;
    else if (!$stable(threshold)) same_limit_for <= '0;
    else if (same_limit_for != LIMIT_WIDTH'(NEW_LIMIT_TAKEN)) begin
      same_limit_for <= same_limit_for + 1'b1;
    end
  end
  wire threshold_steady = threshold != '0 && $stable(threshold) &&
    same_limit_for == LIMIT_WIDTH'(NEW_LIMIT_TAKEN);

  assert_mailbox_request_timeout_below: assert property (
      end_unanswered && threshold_steady && next_most < limit |->
        end_status == MAILBOX_UNSUPPORTED
  );

  assert_mailbox_request_timeout_reached: assert property (
      end_timeout && surely_counts && threshold_steady &&
        next_least >= limit |-> end_status == MAILBOX_ABORT
  );

  assert_mailbox_request_timeout_retrain: assert property (
      end_timeout && surely_not |-> end_status == MAILBOX_UNSUPPORTED
  );

  // Error is reported to software as the last of them ends, within a few
  // clocks before or after, and never without them. The limit is a choice of
  // this checker.
  localparam int REPORTED_WITHIN = 4;
  wire surely_over = end_timeout && surely_counts && threshold_steady &&
    next_least >= limit;
  wire maybe_over = (end_unanswered || canceled_up) &&
    next_most >= limit;
  logic [2*REPORTED_WITHIN-1:0] reported_ago, maybe_over_ago;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {reported_ago, maybe_over_ago} <= '0;
    end else begin
      reported_ago <= (2*REPORTED_WITHIN)'({reported_ago, reported});
      maybe_over_ago <= (2*REPORTED_WITHIN)'({maybe_over_ago, maybe_over});
    end
  end

  assert_mailbox_request_timeout_eventually_reported: assert property (
      surely_over ##REPORTED_WITHIN 1'b1 |-> reported || reported_ago != '0
  );

  assert_mailbox_request_reported_cause: assert property (
      $rose(reported) ##REPORTED_WITHIN threshold_steady |->
        maybe_over || maybe_over_ago != '0
  );

  // "Observed N timeouts" means that the time of each has ended. An access that
  // ends only because the Link ended doesn't count.
  logic [STREAK_WIDTH-1:0] timed_most;
  logic [2*REPORTED_WITHIN-1:0] timed_over_ago;
  logic settles_timed;
  wire timed_out = end_unanswered && time_up;
  wire timed_over = (timed_out || canceled_up) &&
    NEXT_WIDTH'(timed_most) + 1'b1 >= limit;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {timed_most, timed_over_ago, settles_timed} <= '0;
    end else begin
      settles_timed <= (timed_out || takes && canceled_up_q) && in_doubt &&
        timed_most != '1;
      if (settles_timed) begin
        if (timed_most > STREAK_WIDTH'(counted)) begin
          timed_most <= timed_most - 1'b1;
        end
      end else if (timed_out || takes && canceled_up_q) begin
        timed_most <= timed_most + STREAK_WIDTH'(timed_most != '1);
      end else if (end_now && end_answered) timed_most <= '0;
      timed_over_ago <= (2*REPORTED_WITHIN)'({timed_over_ago, timed_over});
    end
  end

  assert_mailbox_request_reported_timeouts: assert property (
      $rose(reported) ##REPORTED_WITHIN threshold_steady && timeout_steady |->
        timed_over || timed_over_ago != '0
  );

  // It isn't reported to software as one either
  assert_mailbox_request_timed_abort: assert property (
      end_unanswered && threshold_steady && timeout_steady && !timed_over |->
        end_status == MAILBOX_UNSUPPORTED
  );

  // One of two identical requests was sent, then the second with its own tag.
  // The Stall or answer of the first arrives while it is still open which of
  // them was sent. Later each rule checks an access again that isn't in doubt.
  logic [4:0] doubt_tag;
  logic doubt_after, doubt_before;
  wire doubt_answer = may_have_left && doubt_after && rx_answer &&
    tag(rx_packet) == doubt_tag;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {doubt_tag, doubt_after, doubt_before} <= '0;
    end else begin
      if (out_fits && older_may_leave) doubt_tag <= tag(tx_packet);
      if (out_fits) doubt_after <= 1'b0;
      else if (rx_starts) doubt_after <= may_have_left;
      doubt_before <= doubt_before || takes && in_doubt;
    end
  end

  // Answer with the tag of another access changes nothing. An access that
  // ends answered therefore had an answer with its own tag, or with that of the
  // one packet that can have been it.
  logic tag_answered;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      tag_answered <= 1'b0;
    end else begin
      tag_answered <= !takes && !out_starts && !out_fits &&
        (tag_answered || doubt_answer || out_after && rx_answer &&
          tag(rx_packet) == tag(out_packet));
    end
  end

  assert_mailbox_request_answered_by_tag: assert property (
      end_now && end_answered |-> tag_answered
  );

  cover_mailbox_request_doubt_ends: cover property (
      in_doubt && out_leaves && tag(tx_packet) != doubt_tag
  );

  cover_mailbox_request_doubt_stalled: cover property (
      doubt_answer && status(rx_packet) == STATUS_STALL
  );

  cover_mailbox_request_doubt_answered: cover property (
      doubt_answer && status(rx_packet) == STATUS_SUCCESS
  );
  wire clear_again = doubt_before && !in_doubt;

  cover_mailbox_request_doubt_then_below: cover property (clear_again && out_left &&
    end_unanswered && threshold_steady && next_most < limit);

  cover_mailbox_request_doubt_then_cause: cover property (clear_again && out_left ##0
    $rose(reported) ##REPORTED_WITHIN threshold_steady);

  cover_mailbox_request_doubt_then_timeouts: cover property (clear_again && out_left ##0
    $rose(reported) ##REPORTED_WITHIN threshold_steady && timeout_steady);

  cover_mailbox_request_doubt_then_abort: cover property (clear_again && out_left &&
    end_unanswered && threshold_steady && timeout_steady && !timed_over);

  // Answer that is on the pins before the timeout never counts as a timeout,
  // not even by one clock, if software doesn't change the time from the clock
  // on in which the request was sent. The request may have been canceled.
  logic alone, fixed_q, up_q, left_up_q, in_time;
  wire fixed = fixed_q && $stable(timeout_cycles);
  wire up = up_q || time_is_up;
  wire left_up = left_up_q || left_time_is_up;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {alone, fixed_q, up_q, left_up_q, in_time} <= '0;
    end else begin
      alone <= takes ? takes_mine && !taken : alone;
      fixed_q <= left ? fixed : leaves_mine;
      up_q <= !takes && up;
      left_up_q <= left && left_up;
      in_time <= in_time ||
        alone && answers_mine && fixed && !(up && left_up);
    end
  end

  assert_mailbox_request_in_time_not_reported: assert property (
      in_time && alone && fixed |-> !$rose(reported)
  );

  assert_mailbox_request_in_time_answered: assert property (
      ends_mine && in_time && fixed &&
      (status(answer) == STATUS_SUCCESS || has_data(opcode(answer))) |->
        end_answered
  );

  // The same for a request that the end of the Link has cut off in time
  logic cut_q;
  wire cut_in_time = cut_q ||
    waits_now && link_ends && !(up_q && (!left || left_up_q));
  always_ff @(posedge clk or posedge rst) begin
    if (rst) cut_q <= 1'b0;
    else cut_q <= cut_in_time;
  end

  assert_mailbox_request_cut_not_reported: assert property (
      cut_in_time && alone |-> !$rose(reported)
  );

  assert_mailbox_request_cut_no_abort: assert property (
      ends_mine && cut_in_time && end_status == MAILBOX_ABORT |->
        answered && status(answer) == STATUS_ABORT
  );

  // Adapter holds a request back until its timeout, or until RDI goes down,
  // with a threshold of one timeout
  logic held_back;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      held_back <= 1'b0;
    end else begin
      held_back <= !takes && (held_back ||
        busy && out_held && !out_over && rdi_active);
    end
  end
  wire held_ends = ends_mine && held_back && !left && threshold == 1 &&
    end_status == MAILBOX_UNSUPPORTED;

  cover_mailbox_request_held_back_times_out: cover property (
      held_ends && !no_link && time_is_up
  );

  cover_mailbox_request_held_back_goes_down: cover property (
      held_ends && no_link && !up
  );

  // Time ends in the clock of the end of the Link, and up to three clocks
  // after it, with a threshold of one timeout
  logic [2:0] ended_ago;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) ended_ago <= '0;
    else ended_ago <= {ended_ago[1:0], link_ends};
  end
  for (genvar i = 0; i < 4; i++) begin : g_end
    wire ended = i == 0 ? link_ends : ended_ago[i-1];

    cover_mailbox_request_time_up_after_end: cover property (
        ended && cut_in_time && alone && left && !answered && threshold == 1 &&
          left_age == AGE_WIDTH'(timeout_cycles) && fixed
    );
  end

  // Each Stall in time restarts the full time of the request, counted from the
  // clock in which it was complete on the pins
  logic stalled_in_time, stall_up_q;
  logic [AGE_WIDTH-1:0] stall_age;
  wire stall_up = stall_up_q || timeout_cycles != '0 &&
    stall_age >= AGE_WIDTH'(timeout_cycles);
  wire stall_counts = stalls_mine && waits_now && fixed && !stall_up &&
    (timeout_cycles == '0 || stall_age + AGE_WIDTH'(STALL_BEFORE) <=
      AGE_WIDTH'(timeout_cycles));
  always_ff @(posedge clk or posedge rst) begin
    if (rst) {stalled_in_time, stall_up_q, stall_age} <= '0;
    else if (takes_mine || stall_counts) begin
      stalled_in_time <= !takes_mine;
      stall_up_q <= 1'b0;
      stall_age <= AGE_WIDTH'(!takes_mine);
    end else begin
      stall_up_q <= stall_up;
      if (stall_age != '1) stall_age <= stall_age + 1'b1;
    end
  end

  assert_mailbox_request_stall_restarts: assert property (
      ends_mine && stalled_in_time && fixed && !answered && !tag_closed_q &&
      !no_link |-> stall_up
  );

  // Remote may send any number of Stalls, one directly after the other
  cover_mailbox_request_two_stalls: cover property (
      (waits_now throughout (stalls_mine ##2 stalls_mine ##[1:$] answers_mine))
        ##[1:$] ends_mine && end_status == MAILBOX_SUCCESS
  );

  cover_mailbox_request_stall_restarts: cover property (
      ends_mine && stalled_in_time && fixed && !answered && !tag_closed_q &&
        !no_link && time_is_up
  );

  // Success that doesn't fit its request is ignored. Such a read is never
  // reported to software as successful, and its timeout still ends it.
  assert_mailbox_request_success_has_data: assert property (
      ends_mine && end_status == MAILBOX_SUCCESS && !has_data(opcode(mine)) |->
        answered && has_data(opcode(answer))
  );
  logic misfit_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      misfit_q <= 1'b0;
    end else begin
      misfit_q <= misfit_q || my_answer && clean_answer &&
        status(rx_packet) == STATUS_SUCCESS && !answers_mine;
    end
  end

  cover_mailbox_request_misfit_ends: cover property (
      ends_mine && misfit_q && !answered && !no_link && time_is_up
  );

  cover_mailbox_request_in_time_last: cover property (
      alone && answers_mine && fixed && !up && !waits &&
        age + 1'b1 == AGE_WIDTH'(timeout_cycles)
  );

  cover_mailbox_request_reported_canceled: cover property (
      canceled_up && next_most >= limit ##[0:REPORTED_WITHIN]
        $rose(reported)
  );

  cover_mailbox_request_timeout_reported: cover property (
      $rose(reported) && at_least != '0
  );

  // Link that goes down drops the request, and software doesn't keep waiting
  // even without a timeout
  localparam int DROPPED_WITHIN = 8;

  assert_mailbox_request_dropped_when_link_gone: assert property (
      (waits_now && link_gone) [*DROPPED_WITHIN] |-> end_valid || forgets
  );

  cover_mailbox_request_ends_when_link_goes: cover property (
      timeout_cycles == '0 && waits_now && left && !link_gone ##1 link_gone
        ##[1:DROPPED_WITHIN] ends_mine
  );

  assert_mailbox_request_abort_needs_abort_or_timeout: assert property (
      ends_mine && end_status == MAILBOX_ABORT && timeout_steady &&
        !closed_badly |->
        answered && status(answer) == STATUS_ABORT ||
        !answered_ago[SEEN-1] && time_is_up
  );

  assert_mailbox_request_error_header_from_refusal: assert property (
      ends_mine && end_header_valid && !closed_badly |->
        answered && status(answer) inside {STATUS_ABORT, STATUS_UNSUPPORTED} &&
        end_header == data(answer)
  );

  // Answer that has arrived isn't lost, also if RDI goes down directly after
  // it. If the time ends just then, either may come first.
  assert_mailbox_request_answer_used: assert property (
      ends_mine && (answered_ago[SEEN-1] ||
        answered && !time_is_up && timeout_steady) |->
        end_status == (status(answer) == STATUS_SUCCESS ? MAILBOX_SUCCESS :
          status(answer) == STATUS_ABORT ? MAILBOX_ABORT : MAILBOX_UNSUPPORTED)
        && end_header_valid == (status(answer) != STATUS_SUCCESS &&
          has_data(opcode(answer)))
  );

  assert_mailbox_request_answer_ends: assert property (
      waits_now && answered_ago[SEEN-1] |-> end_valid || forgets
  );

  // RDI goes down in the clock after the answer, and in the clock after that
  cover_mailbox_request_answered_going_down: cover property (
      answers_mine && waits_now ##1 !rdi_up ##[1:$]
        ends_mine && end_status == MAILBOX_SUCCESS
  );

  cover_mailbox_request_answered_before_down: cover property (
      answers_mine && waits_now ##1 rdi_up && waits_now ##1 !rdi_up ##[0:$]
        ends_mine && end_status == MAILBOX_SUCCESS
  );

  // Answer to an older request arrived just before RDI went down, and the
  // access of the next Link has its own answer
  logic answered_last, old_answered;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {answered_last, old_answered} <= '0;
    end else begin
      answered_last <= rdi_up && busy && rx_closes &&
        open_as_it_began[tag(rx_packet)] &&
        status(rx_packet) == STATUS_SUCCESS;
      old_answered <= old_answered || answered_last && !rdi_up && !taken;
    end
  end

  cover_mailbox_request_next_link_answered: cover property (
      ends_mine && old_answered && answered && end_status == MAILBOX_SUCCESS
  );

  // Next trigger of software arrives in the clock in which RDI goes down
  // after an answer, and up to three clocks later. The other cover has a Stall
  // before the answer.
  logic [3:0] fell_behind;
  logic stalled_before;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {fell_behind, stalled_before} <= '0;
    end else begin
      fell_behind <= {fell_behind[2:0], answered_last && !rdi_up};
      stalled_before <= takes_mine ? 1'b0 :
        stalled_before || stalls_mine && waits_now;
    end
  end
  for (genvar i = 0; i < 4; i++) begin : g_next
    wire fell = i == 0 ? answered_last && !rdi_up : fell_behind[i-1];

    cover_mailbox_request_trigger_after_end: cover property (fell && trigger && !busy);
  end

  cover_mailbox_request_stalled_going_down: cover property (
      stalled_before && answers_mine && waits_now ##1 !rdi_up ##[1:$]
        ends_mine && end_status == MAILBOX_SUCCESS
  );

  // Answer that ends too late, and the access ends without it
  cover_mailbox_request_answered_too_late: cover property (
      waits_now && after_q && !tag_closed_q && !link_stands && rx_answer &&
        tag(rx_packet) == my_tag ##[0:$] ends_mine
  );

  // Software waits no longer than the timeout that it has set, once until the
  // request is sent and once more for its answer. Each Stall restarts the time.
  // The rest is for the start and the end in the block itself.
  localparam int LATE = 2 * TAKEN;
  logic [AGE_WIDTH-1:0] same_time_for;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) same_time_for <= '0;
    else if (takes_mine || !$stable(timeout_cycles)) same_time_for <= '0;
    else if (same_time_for != '1) same_time_for <= same_time_for + 1'b1;
  end

  // A shorter timeout that is just being written has until the next clock, so
  // the longer of both counts. The setting without a timeout counts as longer
  // than any value.
  wire [23:0] time_before = $past(timeout_cycles);
  wire time_set = timeout_cycles != '0 && time_before != '0;
  wire [AGE_WIDTH-1:0] end_by = AGE_WIDTH'(LATE) + AGE_WIDTH'(
    timeout_cycles > time_before ? timeout_cycles : time_before);

  assert_mailbox_request_ends_in_time: assert property (
      waits_now && time_set && (left ? left_age : age) > end_by &&
        same_time_for > end_by |-> end_valid || forgets
  );

  // Stall with the tag of another access doesn't extend its time
  assert_mailbox_request_time_by_tag: assert property (
      busy && time_set && out_left && out_left_age > end_by &&
        same_time_for > end_by |-> end_valid || forgets
  );

  // The same for a request that a reset has canceled after it was sent late
  cover_mailbox_request_canceled_in_time: cover property (
      canceled && out_left && !out_answered && !out_over &&
        timeout_cycles != '0 && timeout_steady &&
        out_age > AGE_WIDTH'(timeout_cycles)
  );

  cover_mailbox_request_second_full_time: cover property (
      ends_mine && left && timeout_cycles != '0 && !answered &&
        !tag_closed_q && !no_link && age > timeout_cycles + AGE_WIDTH'(LATE)
  );

  // Only such an answer can have ended it, as its timeout was never reached
  cover_mailbox_request_other_destination: cover property (
      ends_mine && answered && !up && !no_link &&
        dstid(answer) != ID_REMOTE_ADAPTER
  );

  cover_mailbox_request_reserved_bit: cover property (
      ends_mine && end_status == MAILBOX_SUCCESS && answered &&
        {answer[60:59], answer[55:35], answer[28:27], answer[13:6]} != '0
  );

  cover_mailbox_request_sent: cover property (leaves_mine && watching);

  // Checked although another request with the same enables was sent before it
  logic alike_before;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      alike_before <= 1'b0;
    end else begin
      alike_before <= alike_before ||
        leaves && looks_alike(byte_enables(tx_packet)) && watch_off;
    end
  end

  cover_mailbox_request_behind_alike: cover property (
      ends_mine && alike_before && answered && end_status == MAILBOX_SUCCESS
  );

  // Software may write any opcode, and each one that isn't a register request
  // is answered here
  for (genvar i = 0; i < 2 ** $bits(opcode_t); i++) begin : g_opcode
    if (!is_request(opcode_t'(i))) begin : g_kept_here
      cover_mailbox_request_kept_here: cover property (
          ends_mine && opcode(mine) == opcode_t'(i) &&
            end_status == MAILBOX_UNSUPPORTED
      );
    end
  end

  cover_mailbox_request_read_succeeds: cover property (
      ends_mine && end_status == MAILBOX_SUCCESS && !has_data(opcode(mine))
  );

  cover_mailbox_request_aborted_by_remote: cover property (
      ends_mine && end_status == MAILBOX_ABORT && answered
  );

  cover_mailbox_request_second_timeout: cover property (
      end_timeout && at_least != '0 && end_status == MAILBOX_ABORT
  );

  // Remote has used all four credits and answers nothing
  cover_mailbox_request_timeout_unsent: cover property (
      ends_mine && end_timeout && surely_counts && !left
  );

  // It waits for the end of a Retrain, and one before it and one after it count
  cover_mailbox_request_timeout_retrain: cover property (
      end_timeout && surely_not && at_least != '0 ##[1:$]
        end_timeout && at_least == 1'b1 && end_status == MAILBOX_ABORT
  );

  cover_mailbox_request_ends_with_error_header: cover property (ends_mine && end_header_valid);

  // PHY may refuse the requests that it still holds as its Link goes down.
  // It then answers for the remote and returns the credit in the same packet.
  wire refused_with_credit = rx_answer &&
    status(rx_packet) == STATUS_UNSUPPORTED && credit_return(rx_packet);

  cover_mailbox_request_refused_going_down: cover property (
      refused_with_credit && link_gone && waits_now && left
        ##[1:DROPPED_WITHIN] ends_mine && answered && end_header_valid
  );

  // In Reset the access has ended for software, and the next one is still sent
  cover_mailbox_request_refused_in_reset: cover property (
      refused_with_credit && in_reset && a_tag_left && !busy &&
        tag(rx_packet) == last_tag ##[1:$] tx_starts
  );

  cover_mailbox_request_ends_without_resp: cover property (
      ends_mine && left && !answered && !no_link
  );

  // The two ways in which an older request affects the next. It is still queued
  // when the next is accepted, or its answer arrives while the next one waits.
  logic late_queued;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) late_queued <= 1'b0;
    else late_queued <= late_queued || takes && watching && !left;
  end

  cover_mailbox_request_leaves_late: cover property (
      watching && late_queued && leaves_mine
  );
  wire rx_final = rx_answer && status(rx_packet) != STATUS_STALL;
  wire old_answer = rx_final && waits_now && !answered &&
    !(left && tag(rx_packet) == my_tag);

  cover_mailbox_request_stale_answer: cover property (
      old_answer ##[1:$] ends_mine && end_status == MAILBOX_SUCCESS
  );

  cover_mailbox_request_stale_answer_early: cover property (
      old_answer && !left ##[1:$] ends_mine && end_status == MAILBOX_SUCCESS
  );

endmodule
