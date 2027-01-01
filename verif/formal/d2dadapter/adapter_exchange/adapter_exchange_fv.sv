// Checks the parameter exchange of two Adapters. Each sends its capabilities
// once, and the bits that both have set select the flit format, line by line as
// in the spec's truth table for Streaming.

module adapter_exchange_fv
  import verif_cfg_pkg::*;
  import sideband_packet_pkg::*;
  import spec_flit_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic rdi_active,
  input logic rdi_up,
  input logic restart,
  input logic goes_down,
  input logic remote_down,
  input logic [2:0] speed,
  input logic advanced_package,
  input logic [63:0] own_caps,
  input logic rx_valid,
  input logic [127:0] rx_packet,
  input logic tx_valid,
  input logic [127:0] tx_packet,
  input logic tx_ready,
  input logic tx_left,
  input logic [63:0] tx_left_header,
  input logic tx_dropped,
  input logic format_ready,
  input logic all_shut,
  input logic timed_out,
  input logic [23:0] timeout_cycles,
  input logic retry,
  input format_t format,
  input logic success,
  input logic invalid,
  input logic fdi_inband_pres
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  /////////////////
  // Environment //
  /////////////////
  // The local Adapter advertises only the formats that are built, one Stack and
  // Streaming, and Retry with any flit format.
  assume_adapter_exchange_local_formats_built: assume property (
      (own_caps[27:23] & ~5'(FORMATS >> 2)) == '0
  );

  assume_adapter_exchange_local_caps_streaming_with_retry: assume property (
    own_caps[CAP_STREAMING] &&
    own_caps[CAP_STACK0] && own_caps[CAP_RETRY] && !own_caps[CAP_RETIMER]);

  // Each message leaves the queue once or is dropped
  logic queued;
  wire tx_taken = tx_valid && tx_ready;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) queued <= 1'b0;
    else queued <= tx_taken || queued && !tx_left && !tx_dropped;
  end

  // Message in flight as RDI goes down is reported some clocks later. The
  // number holds for a sideband of 32 bits, and a narrower one needs more
  // clocks.
  localparam int ON_ITS_WAY = 8;
  logic [ON_ITS_WAY-1:0] ended;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) ended <= '0;
    else ended <= {ended[ON_ITS_WAY-2:0], tx_dropped};
  end

  assume_adapter_exchange_pending_header_is_queued: assume property (
      tx_left && !tx_dropped && ended == '0 |-> queued
  );

  assume_adapter_exchange_pending_header_is_capability_message: assume property (
    tx_left |->
    is_msg_64(packet_t'(tx_left_header), CODE_ADV_CAP, SUB_CAP_ADAPTER));

  // Rate changes only in training
  assume_adapter_exchange_speed_stable_while_active: assume property (
    rdi_active && $past(rdi_active) |->
    $stable(speed) && $stable(advanced_package));

  ////////////////////////////
  // Exchanged capabilities //
  ////////////////////////////
  // A message queued for a Link that has ended doesn't count, though it may
  // still leave
  logic [63:0] sent, heard;
  logic for_this_link, is_sent, is_heard;
  wire says_caps = rx_valid && is_msg_64(rx_packet, CODE_ADV_CAP,
    SUB_CAP_ADAPTER) && msginfo(rx_packet) == INFO_REGULAR;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {sent, heard} <= '0;
      {for_this_link, is_sent, is_heard} <= '0;
    end else begin
      if (tx_taken) sent <= data(tx_packet);
      for_this_link <= !restart && (for_this_link || tx_taken);
      is_sent <= !restart &&
        (is_sent || for_this_link && tx_left && rdi_up);
      if (says_caps && !is_heard) heard <= data(rx_packet);
      is_heard <= !remote_down && (is_heard || says_caps);
    end
  end

  assert_adapter_exchange_advertised_bits_match_capability: assert property (
    tx_valid |->
    is_msg_64(tx_packet, CODE_ADV_CAP, SUB_CAP_ADAPTER) &&
    msginfo(tx_packet) == INFO_REGULAR && data(tx_packet) == own_caps);

  ////////////////////////
  // Format truth table //
  ////////////////////////
  // One line for each format, and x is a bit that doesn't matter. The bits are
  // Raw Format and then Formats 2 to 6.
  function automatic logic [6:0] agreed(input logic [63:0] c);
    casez ({c[CAP_RAW_FORMAT], c[CAP_FORMAT_2], c[CAP_FORMAT_3],
            c[CAP_FORMAT_4], c[CAP_FORMAT_5], c[CAP_FORMAT_6]})
      6'b1?????: return 7'b0000010;
      6'b0100?0: return 7'b0000100;
      6'b0?10?0: return 7'b0001000;
      6'b0??1?0: return 7'b0010000;
      6'b000010: return 7'b0100000;
      6'b0????1: return 7'b1000000;
      default: return '0;
    endcase
  endfunction

  // Up to these rates the raw bit error rate is 1E-27. Above them no flit
  // format may run without Retry.
  wire needs_retry = advanced_package ? speed > 3'd2 : speed > 3'd1;

  wire [63:0] both = sent & heard;
  wire [6:0] line = agreed(both);
  wire is_raw = line[1];
  wire works = line != '0 && both[CAP_STREAMING] && both[CAP_STACK0] &&
    !heard[CAP_RETIMER] && (is_raw || both[CAP_RETRY] || !needs_retry);

  // Result is computed once for each Link, as soon as both messages have
  // arrived and no data in the format of the last Link is in flight
  logic judged;
  wire judge = is_sent && is_heard && rdi_active && !judged && all_shut;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) judged <= 1'b0;
    else judged <= !restart && (judged || judge);
  end

  // Gate that never shuts ends in the timeout of the exchange. A Retrain only
  // pauses the timeout. A Stall from the remote or a Link that goes down
  // restarts it.
  localparam int SHORT_WAIT = 3;
  wire waits = is_sent && is_heard && !judged && !all_shut && !restart &&
    !goes_down && !rx_valid && timeout_cycles == SHORT_WAIT;
  logic [1:0] waited;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) waited <= '0;
    else waited <= !waits ? '0 : waited + 2'(rdi_active && waited != '1);
  end

  assert_adapter_exchange_wait_times_out: assert property (
      waits && rdi_active && waited == 2'(SHORT_WAIT) |-> timed_out
  );

  cover_adapter_exchange_wait_paused: cover property (
      waits && !rdi_active && waited != '0 ##1 timed_out
  );

  assert_adapter_exchange_no_common_format_blocks_link_up: assert property (
    invalid == (judge && !works));

  assert_adapter_exchange_common_format_accepted: assert property (
    judge && works && !restart |=> success);

  assert_adapter_exchange_success_only_with_common_format: assert property (
    $rose(success) |->
    $past(judge && works));

  // Raw Format has no bit of its own in `format`
  assert_adapter_exchange_format_from_truth_table: assert property (
    $rose(success) |->
    format == $past(is_raw ? '0 : line));

  assert_adapter_exchange_retry_only_if_both_support: assert property (
    $rose(success) |->
    retry == $past(both[CAP_RETRY] && !is_raw));

  assert_adapter_exchange_format_stable_after_success: assert property (
      success && $past(success) |-> $stable({format, retry})
  );

  assert_adapter_exchange_format_changes_only_when_shut: assert property (
      ##1 !$stable({format, retry}) |-> $past(all_shut)
  );

  assert_adapter_exchange_retimer_partner_refused: assert property (
      judge && heard[CAP_RETIMER] |-> invalid
  );

  // Covers a remote that supports only Raw Format
  assert_adapter_exchange_raw_taken_if_both_advertise_it: assert property (
    judge && !restart &&
    sent[CAP_RAW_FORMAT] && heard[CAP_RAW_FORMAT] && heard[CAP_STREAMING] &&
    heard[CAP_STACK0] && !heard[CAP_RETIMER] |=> success && format == '0);

  ///////////////////
  // Link presence //
  ///////////////////
  // `pl_inband_pres` rises on FDI only after a successful exchange and once the
  // mainband uses the agreed format
  assert_adapter_exchange_presence_only_after_format: assert property (
    $rose(fdi_inband_pres) |->
    $past(success && format_ready && rdi_active));

  ////////////
  // Covers //
  ////////////
  for (genvar f = 2; f <= 6; f++) begin : g_format
    if ((FORMATS >> f) % 2 == 1) begin : g_built
      cover_adapter_exchange_format_from_truth_table: cover property (
          $rose(success) && format[f] ##[1:$] $rose(fdi_inband_pres)
      );
    end
  end

  cover_adapter_exchange_raw: cover property ($rose(success) && format == '0);

  cover_adapter_exchange_no_retry: cover property (
    judge && !is_raw && line != '0 &&
    both[CAP_STREAMING] && both[CAP_STACK0] && invalid);

  cover_adapter_exchange_no_common_format: cover property (judge && line == '0);

  cover_adapter_exchange_raw_after_flit_format: cover property (
      $rose(success) && format[6] ##[1:$] $rose(success) && format == '0
  );

endmodule

bind AdapterExchangeView adapter_exchange_fv u_fv (.*);
