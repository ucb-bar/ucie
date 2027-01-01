// Checks the register requests of the remote. Requests from before a Link are
// dropped, and each request of the Link gets one completion, also during
// training.

module remote_requests_props
  import sideband_packet_pkg::*;
(
  input logic clk,
  input logic rst,

  // Start of a training, and the end of the Link that it began
  input logic link_starts,
  input logic link_ends,
  input logic rdi_in_reset,
  input logic rdi_inband_pres,
  input logic rx_good,
  input packet_t rx_packet,
  input logic tx_start,

  // Link reset of software
  input logic stops,
  input logic tx_done,
  input packet_t tx_packet,

  // PHY hasn't acknowledged the wake request, so nothing may start on
  // `lp_cfg`. A missing credit is no reason to wait here, as "The Transmitter
  // must not check for credits before sending Register Access Completions".
  input logic tx_asleep,
  input logic tx_no_credit,

  // Interface to the registers
  input logic regs_req_valid,
  input logic regs_req_ready,
  input logic regs_resp_valid,
  input logic regs_resp_ready,

  // Undriven, selects the cycle from which the registers accept and answer
  // requests. While it is 0 nothing is assumed about them.
  input logic regs_play_along,

  // Arbitrary tag that never changes, so the rules for it hold for all tags
  input logic [4:0] tracked_tag
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam id_t REMOTE_DIE = 3'b100;
  wire asks_any = rx_good && is_register_request(opcode(rx_packet));
  wire asks = asks_any && tag(rx_packet) == tracked_tag;

  // Only the remote die gets completions on this port. A Stall isn't the final
  // answer, which follows it.
  wire completes = tx_done && is_completion(opcode(tx_packet));
  wire answers = completes && tag(tx_packet) == tracked_tag;
  wire answers_last = answers && status(tx_packet) != STATUS_STALL;

  // Link is present from its start until it goes down again
  logic link_here;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) link_here <= 1'b0;
    else link_here <= link_starts || link_here && !link_ends;
  end

  // Request with this tag that arrived in this Link and has no answer yet
  logic open;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      open <= 1'b0;
    end else begin
      open <= (link_starts || link_here && !link_ends) &&
        (asks || open && !answers_last && !link_starts);
    end
  end

  // "It must be unique for all outstanding requests that require a completion"
  assume_remote_requests_tag_unique: assume property (
      asks && link_here |-> !open || answers_last
  );

  assert_remote_requests_answer_requested: assert property (
      answers && link_here |-> open
  );

  // Completions pass the local requests, so not even the start of one is
  // allowed without a request
  wire completion_starts = tx_start && is_completion(opcode(tx_packet));

  assert_remote_requests_start_requested: assert property (
      completion_starts && tag(tx_packet) == tracked_tag && link_here |-> open
  );

  // Adapter always answers in time, so it never sends a Stall. The other
  // values of the status are reserved.
  assert_remote_requests_answer_status: assert property (
      completes |-> is_final_status(tx_packet)
  );

  cover_remote_requests_sends_success: cover property (
      completes && status(tx_packet) == STATUS_SUCCESS
  );

  cover_remote_requests_sends_unsupported: cover property (
      completes && status(tx_packet) == STATUS_UNSUPPORTED
  );

  cover_remote_requests_sends_abort: cover property (
      completes && status(tx_packet) == STATUS_ABORT
  );

  // "Completer must send a Stall once every 4ms if it is not ready". Without a
  // Stall the answer itself has to be sent by then. Only a clock in which the
  // PHY is still waking up doesn't count.
  localparam int STALL_CYCLES = 64, AGE_WIDTH = $clog2(STALL_CYCLES + 2);
  logic [AGE_WIDTH-1:0] open_age;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) open_age <= '0;
    else if (asks || !open || !regs_play_along) open_age <= '0;
    else if (!tx_asleep && open_age != '1) open_age <= open_age + 1'b1;
  end

  assert_remote_requests_answered_in_time: assert property (
      open && !answers_last && !link_ends |->
        open_age < AGE_WIDTH'(STALL_CYCLES)
  );

  assert_remote_requests_eventually_answered: assert property (
      open && regs_play_along |-> s_eventually (answers_last || link_ends)
  );

  cover_remote_requests_answer_without_credit: cover property (
      tx_start && is_completion(opcode(tx_packet)) && tx_no_credit
  );

  // Link reset of software stops none of the answers
  cover_remote_requests_answers_in_reset: cover property (
      link_here && stops throughout (asks ##[1:$] answers_last)
  );

  // Four requests of the remote and one of the local Protocol Layer
  localparam int MOST = 5, WIDTH = $clog2(MOST + 1);
  logic [WIDTH-1:0] regs_owe;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      regs_owe <= '0;
    end else begin
      regs_owe <= regs_owe + WIDTH'(regs_req_valid && regs_req_ready) -
        WIDTH'(regs_resp_valid && regs_resp_ready && regs_owe != '0);
    end
  end

  assume_remote_requests_regs_stay: assume property (
      regs_play_along |=> regs_play_along
  );

  assume_remote_requests_regs_take: assume property (
      regs_play_along && regs_req_valid |->
        s_eventually (regs_req_ready || !regs_req_valid)
  );

  // Requirement on the register block, which its own target has to prove. The
  // block accepts a request and answers it, each within this many clocks.
  localparam int REGS_WITHIN = 8, WAIT_WIDTH = $clog2(REGS_WITHIN + 1);
  logic [WAIT_WIDTH-1:0] take_wait, answer_wait;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {take_wait, answer_wait} <= '0;
    end else begin
      take_wait <= !regs_play_along || !regs_req_valid || regs_req_ready ||
        regs_owe != '0 ? '0 : take_wait + 1'b1;
      answer_wait <= !regs_play_along || regs_owe == '0 || regs_resp_valid ?
        '0 : answer_wait + 1'b1;
    end
  end

  assume_remote_requests_regs_take_in_time: assume property (
      take_wait < WAIT_WIDTH'(REGS_WITHIN)
  );

  assume_remote_requests_regs_answer: assume property (
      answer_wait < WAIT_WIDTH'(REGS_WITHIN)
  );

  // Request from before the training is dropped, and the request of the new
  // Link with the same tag is answered
  logic old_asked;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) old_asked <= 1'b0;
    else old_asked <= !link_here && (old_asked || asks);
  end

  // Progress is stored, so that a search can continue from there
  logic new_link, new_asked;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {new_link, new_asked} <= '0;
    end else begin
      new_link <= link_starts ? old_asked : new_link && link_here;
      new_asked <= !link_starts && link_here && (new_asked || new_link && asks);
    end
  end

  cover_remote_requests_stale_and_new: cover property (
      new_asked && link_here && answers_last
  );

  cover_remote_requests_before_active: cover property (
      link_here throughout (asks && rdi_in_reset ##[1:$] answers_last)
  );

  cover_remote_requests_in_training: cover property (
      (link_here && rdi_in_reset && !rdi_inband_pres) throughout
        (asks ##[1:$] regs_req_valid && regs_req_ready ##[1:$] answers_last)
  );

endmodule
