// Checks the end-to-end credits for register requests to the remote. The sender
// of the requests keeps the count, and it is either the local side or the
// remote.

module request_credits_props
  import sideband_packet_pkg::*;
#(
  parameter bit SENDER_IS_DUT = 1'b1,

  // The most credits that are counted here, at least four. A remote with more
  // buffers may give more, and some may still be in flight to the sender.
  parameter int MOST = 4
) (
  input logic clk,
  input logic rst,

  // Sender starts with all of its credits again, and its earlier requests
  // have ended
  input logic fresh,

  // Remote is already in the next Link, so the credits that it gives count
  // there
  input logic early,
  input logic sent,
  input packet_t sent_packet,

  // The other direction, a good packet from the receiver of the requests
  input logic got,
  input packet_t got_packet,

  // Sender certainly has a credit
  output logic credit_left
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Buffers of each side, and the most credits that one message returns
  localparam int CREDITS = 4, MOST_AT_ONCE = 4;
  localparam int WIDTH = $clog2(CREDITS + MOST + MOST_AT_ONCE + 1);
  localparam id_t REMOTE_DIE = 3'b100;

  // Requests to the local Physical Layer also cross RDI, and need none of these
  // credits. A request from the remote uses one whatever its destination is.
  wire takes = sent && is_register_request(opcode(sent_packet)) &&
    (!SENDER_IS_DUT || (dstid(sent_packet) & REMOTE_DIE) == REMOTE_DIE);

  // A set Cr bit returns one credit, and a message returns up to four. "If 1b,
  // indicates one credit return", in any completion or request. The tag only
  // selects the request that is answered, so an unrequested completion returns
  // a credit too.
  logic [WIDTH-1:0] returned;
  always_comb begin
    returned = '0;
    if (got && !is_message(opcode(got_packet))) begin
      returned = WIDTH'(credit_return(got_packet));
    end else if (got && is_msg(got_packet, CODE_NOP, '0) &&
             msginfo(got_packet) <= 16'(MOST_AT_ONCE)) begin
      returned = WIDTH'(msginfo(got_packet));
    end
  end

  logic [WIDTH-1:0] credits;
  logic [WIDTH-1:0] given_early;
  wire [WIDTH-1:0] early_sum = given_early + returned;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) given_early <= '0;
    else if (!early) given_early <= '0;
    else given_early <= early_sum > WIDTH'(MOST) ? WIDTH'(MOST) : early_sum;
  end
  wire [WIDTH-1:0] sum = (fresh ? WIDTH'(CREDITS) + given_early :
    credits - WIDTH'(takes)) + returned;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) credits <= WIDTH'(CREDITS);
    else credits <= sum > WIDTH'(MOST) ? WIDTH'(MOST) : sum;
  end

  // The least number of credits that the sender has. "The Adapter credit
  // counters for register access request are initialized to 4 on Domain Reset
  // exit OR whenever RDI transitions from Reset to Active", so credits from
  // before that may be lost, and the sender isn't required to keep more than
  // four.
  localparam int SURE_WIDTH = $clog2(CREDITS + MOST_AT_ONCE + 1);
  logic [SURE_WIDTH-1:0] sure;
  wire [SURE_WIDTH-1:0] sure_sum = sure - SURE_WIDTH'(takes && sure != '0) +
    SURE_WIDTH'(returned);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) sure <= SURE_WIDTH'(CREDITS);
    else if (fresh || sure_sum > SURE_WIDTH'(CREDITS)) begin
      sure <= SURE_WIDTH'(CREDITS);
    end else begin
      sure <= sure_sum;
    end
  end
  assign credit_left = sure != '0;

  // "The number of outstanding transactions is limited to four at a time"
  wire last_answer = got && is_completion(opcode(got_packet)) &&
    status(got_packet) != STATUS_STALL;
  logic [WIDTH-1:0] unanswered;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) unanswered <= '0;
    else if (fresh) begin
      unanswered <= '0;
    end else begin
      unanswered <= unanswered + WIDTH'(takes) -
        WIDTH'(last_answer && unanswered != '0);
    end
  end

  property p_credit; takes |-> credits != '0 || fresh; endproperty
  property p_four_open;
    takes |-> unanswered < WIDTH'(CREDITS) || last_answer || fresh;
  endproperty
  if (SENDER_IS_DUT) begin : g_dut
    // With only the four initial credits this is the limit of four open
    // requests. A remote with more buffers raises it with the credits that it
    // gives.
    assert_request_credits_open_requests_within_credits: assert property (p_credit);

    cover_request_credits_none_left: cover property (credits == '0);

    // The only available credits arrived in a message with a reserved bit set
    logic odd_gave;
    always_ff @(posedge clk or posedge rst) begin
      if (rst) begin
        odd_gave <= 1'b0;
      end else begin
        odd_gave <= odd_gave || credits == '0 &&
          is_message(opcode(got_packet)) && returned != '0 &&
          {got_packet[60:59], got_packet[28:22], got_packet[13:5]} != '0;
      end
    end

    cover_request_credits_reserved_bit: cover property (odd_gave && takes);

    // All of the first four credits were lost with a Link, either all at once
    // or a few with each Link, and the next Link still has some
    localparam int LOST_WIDTH = $clog2(CREDITS + 1);
    logic [LOST_WIDTH-1:0] lost;
    wire [SURE_WIDTH-1:0] lost_sum = SURE_WIDTH'(lost) +
      SURE_WIDTH'(CREDITS) - sure;
    always_ff @(posedge clk or posedge rst) begin
      if (rst) lost <= '0;
      else if (fresh) begin
        lost <= lost_sum > SURE_WIDTH'(CREDITS) ? LOST_WIDTH'(CREDITS) :
          LOST_WIDTH'(lost_sum);
      end
    end

    cover_request_credits_four_lost: cover property (
        lost == LOST_WIDTH'(CREDITS) && takes
    );
    logic lost_again;
    always_ff @(posedge clk or posedge rst) begin
      if (rst) begin
        lost_again <= 1'b0;
      end else begin
        lost_again <= lost_again || lost != '0 && fresh &&
          sure != SURE_WIDTH'(CREDITS);
      end
    end

    cover_request_credits_lost_twice: cover property (lost_again && takes);
    logic was_empty, came_back;
    always_ff @(posedge clk or posedge rst) begin
      if (rst) begin
        {was_empty, came_back} <= '0;
      end else begin
        {was_empty, came_back} <= {was_empty || credits == '0,
          came_back || was_empty && credits != '0};
      end
    end

    cover_request_credits_credit_reused_at_once: cover property (came_back && takes);
  end else begin : g_remote
    // The only assumption on the remote. It gets four new credits when its RDI
    // enters Active, which isn't visible here, so its own count may be higher.
    assume_request_credits_four_open: assume property (p_four_open);

    // In return every credit comes back, in the Cr bit of a completion, "If 1b,
    // indicates one credit return". The spec gives no time for it. The Adapter
    // returns each credit with its answer at the latest, so with no unanswered
    // request all four are back.
    //
    // Every request is answered (assert_remote_requests_eventually_answered),
    // so every credit comes back, and this rule needs no s_eventually.
    assert_request_credits_all_back: assert property (
        unanswered == '0 && !fresh |-> credits >= WIDTH'(CREDITS)
    );

    cover_request_credits_all_back: cover property (
        unanswered != '0 && !fresh ##1 unanswered == '0 && !fresh
    );

    // No credit is returned that wasn't used, and a new Link has none to return
    assert_request_credits_none_extra: assert property (
        returned != '0 |-> !fresh && credits + returned <= WIDTH'(CREDITS)
    );

    cover_request_credits_last_back: cover property (
        returned != '0 && credits + returned == WIDTH'(CREDITS)
    );

    cover_request_credits_none_left: cover property (credits == '0);
  end

endmodule
