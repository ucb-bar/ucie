// Word side of a die's controller. A word is all data that the Lanes carry
// in one transfer. The interface only observes until an agent sends words.
interface word_if (
  input logic                                 tx_clock,
  input logic                                 tx_ready,
  input logic                                 tx_valid,
  input logic [word_agent_pkg::WORD_BITS-1:0] tx_data,
  input logic                                 rx_clock,
  input logic                                 rx_valid,
  input logic [word_agent_pkg::WORD_BITS-1:0] rx_data,

  // Whole words between the stream engine and the queues to the controller
  input logic                                 chip_clock,
  input logic                                 engine_gives,
  input logic                                 engine_gets,
  input logic [word_agent_pkg::WORD_BITS-1:0] engine_gives_data,
  input logic [word_agent_pkg::WORD_BITS-1:0] engine_gets_data,

  // PHY passes a word to the Adapter
  input logic                                 rdi_gives,

  // Reset of the queue that takes the words from FDI
  input logic                                 rx_reset,

  // Tells the queue to pass on no more words, because LinkError is being
  // entered
  input logic                                 rx_drop,

  // Valid of both directions at the PHY, one word at a time
  input logic [word_agent_pkg::LANE_BITS-1:0] phy_tx_valid,
  input logic [word_agent_pkg::LANE_BITS-1:0] phy_rx_valid
);
  import word_agent_pkg::*;

  // Words sent to and received from the controller so far, by the design or the
  // agent. With nothing in flight, the words given by one die equal those
  // received by the other.
  int unsigned given;
  int unsigned got;
  realtime     last_given;

  // Time of each word since a test last emptied these queues
  realtime given_at [$];
  realtime got_at   [$];

  // Data of each word, used to distinguish the lost words from the others
  logic [WORD_BITS-1:0] given_data [$];
  logic [WORD_BITS-1:0] got_data   [$];
  realtime              rdi_at     [$];

  // Same at FDI, for words that have passed the controller
  realtime              fdi_at   [$];
  logic [WORD_BITS-1:0] fdi_data [$];

  // Time at which the die's reset first reached the receive side, or 0
  realtime     reset_at;

  // Time at which the queue first received the request to drop its words, or 0
  // if it wasn't
  realtime     dropped_at;

  // Number of words that were waiting ahead of each word
  int          ahead [$];
  int unsigned taken;
  int          left_over;

  // Called with nothing in flight. Words that the end of a link removed from
  // the queues were given and never taken, so they aren't ahead of any other
  // word.
  function automatic void restart_times();
    given_at.delete();
    got_at.delete();
    given_data.delete();
    got_data.delete();
    rdi_at.delete();
    fdi_at.delete();
    fdi_data.delete();
    reset_at = 0;
    dropped_at = 0;
    ahead.delete();
    left_over = int'(given - taken);
  endfunction

  always @(posedge chip_clock) begin
    if (engine_gets === 1'b1) begin
      got++;
      got_at.push_back($realtime);
      got_data.push_back(engine_gets_data);
    end
    if (engine_gives === 1'b1) begin
      ahead.push_back(int'(given - taken) - left_over);
      given++;
      last_given = $realtime;
      given_at.push_back($realtime);
      given_data.push_back(engine_gives_data);
    end
  end

  bit                   driving;

  // Words bypass an Adapter that already stalls FDI for its own request
  bit                   sends_on;
  logic                 valid = 1'b0;
  logic [WORD_BITS-1:0] data  = '0;

  // Values that the design's registers sample at an edge
  clocking tx_cb @(posedge tx_clock);
    default input #1step output #0;
    input  tx_ready, tx_valid, tx_data, phy_tx_valid;
    output valid, data;
  endclocking

  clocking rx_cb @(posedge rx_clock);
    default input #1step;
    input rx_valid, rx_data, phy_rx_valid, rdi_gives, rx_reset;
  endclocking

  // Reads the sampled values, as directly after the edge the pins already show
  // the next clock
  always @(rx_cb) begin
    if (rx_cb.rdi_gives === 1'b1) rdi_at.push_back($realtime);
    if (rx_cb.rx_valid === 1'b1 && rx_cb.rx_reset === 1'b0) begin
      fdi_at.push_back($realtime);
      fdi_data.push_back(rx_cb.rx_data);
    end
  end

  always @(posedge rx_reset) if (reset_at == 0) reset_at = $realtime;

  always @(posedge rx_drop)
    if (dropped_at == 0 && rx_drop === 1'b1) dropped_at = $realtime;

  always @(tx_cb) if (tx_cb.tx_valid === 1'b1 && tx_cb.tx_ready === 1'b1) taken++;
endinterface
