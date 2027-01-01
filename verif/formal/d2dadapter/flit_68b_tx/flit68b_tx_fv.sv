// Checks the stream of 68B flits on RDI, byte by byte against a model of the
// spec's rules. A flit starts 4B later in its beat than the flit before, and a
// pause ends the stream with zeros up to a multiple of 256B.

module flit68b_tx_fv
  import verif_cfg_pkg::*;
  import spec_flit_pkg::*;
  import spec_flit_crc_pkg::*;
  import spec_retry_pkg::*;
#(
  localparam int CHUNK_BEATS = FLIT_BYTES / N_BYTES,
  localparam int FLIT68_BYTES = 68,
  localparam int FLIT_MESSAGE = 66,

  // Zero beats that the spec requires after the beat with the header of the
  // pause
  localparam int LEAST_ZERO_BEATS = 2
) (
  input logic clk,
  input logic rst,
  input logic on,
  input logic open,
  input logic sink,
  input logic busy,
  input logic [5:0] fill_nops,
  input logic fdi_irdy,
  input logic fdi_valid,
  input logic [8*N_BYTES-1:0] fdi_data,
  input logic fdi_trdy,
  input logic rdi_irdy,
  input logic rdi_valid,
  input logic [8*N_BYTES-1:0] rdi_data,
  input logic rdi_trdy,
  input logic retry_on,
  input logic retry_run,
  input logic [2:0] retry_may,
  input logic replay_first,
  input number_t last_sent,
  input logic [1:0] payload_command,
  input number_t payload_number,
  input logic [1:0] replay_command,
  input number_t replay_number,
  input logic [1:0] nop_command,
  input number_t nop_number,
  input logic [8*N_BYTES-1:0] row,
  input logic row_bad,
  input logic starts,
  input logic [2:0] start_kind,
  input logic under_way,
  input logic beat_taken,
  input logic [2:0] beat_kind,
  input logic [8*N_BYTES-1:0] beat_data,
  input logic chunk_ends,
  input logic [2:0] flip,
  input logic flip_free,
  input logic flit_done
);

  default disable iff (rst);

  logic fdi_offer, fdi_beat, rdi_offer, rdi_beat;
  assign fdi_offer = fdi_irdy && fdi_valid;
  assign fdi_beat = fdi_offer && fdi_trdy;
  assign rdi_offer = rdi_irdy && rdi_valid;
  assign rdi_beat = rdi_offer && rdi_trdy;
  wire live = on && !sink;

  localparam int PAYLOAD = 0, REPLAY = 1, NOP = 2;

  //////////////////////
  // Reference stream //
  //////////////////////
  // `chunk_place` is the current beat within 256B, and `first_byte` is the byte
  // of this beat at which the next flit starts. If no flit can start in this
  // beat, it is the byte after the end of the beat.
  logic in_stream, pausing;
  logic [1:0] chunk_place;
  logic [6:0] first_byte;
  logic [2:0] zeros;
  logic [5:0] fills;
  wire has_place = first_byte != 7'(N_BYTES) && !pausing;

  // Offer that RDI has sampled and that can't be withdrawn
  logic waits;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) waits <= 1'b0;
    else waits <= rdi_offer && !rdi_trdy;
  end

  // What starts in this beat. A replay needs a new stream, and without Retry a
  // stream may not start with a NOP.
  logic [2:0] picked, held, kind;
  logic pause_picked, pause_held, pause;
  always_comb begin
    picked = '0;
    if (has_place && retry_run) begin
      if (retry_may[REPLAY]) picked[REPLAY] = !(replay_first && in_stream);
      else if (retry_may[PAYLOAD] && fdi_offer) picked[PAYLOAD] = 1'b1;
      else if (retry_may[NOP] || in_stream && fills < fill_nops) begin
        picked[NOP] = 1'b1;
      end
    end
    pause_picked = has_place && in_stream && picked == '0;
  end
  always_ff @(posedge clk) begin
    if (!waits) {held, pause_held} <= {picked, pause_picked};
  end
  assign {kind, pause} = waits ? {held, pause_held} : {picked, pause_picked};

  wire last_zero = zeros + 1 >= LEAST_ZERO_BEATS &&
    int'(chunk_place) == CHUNK_BEATS - 1;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {in_stream, pausing} <= '0;
      {chunk_place, first_byte, zeros, fills} <= '0;
    end else if (!live) begin
      {in_stream, pausing} <= '0;
      {chunk_place, first_byte, zeros, fills} <= '0;
    end else if (rdi_beat) begin
      chunk_place <= chunk_place + 1'b1;
      if (pausing) begin
        zeros <= last_zero ? '0 : zeros + 1'b1;
        if (last_zero) {in_stream, pausing} <= '0;
      end else if (pause) begin
        pausing <= 1'b1;
        first_byte <= '0;
      end else begin
        in_stream <= 1'b1;
        first_byte <= has_place ?
          first_byte + 7'(FLIT68_BYTES - N_BYTES) : '0;
        if (kind[NOP]) fills <= fills + 6'(fills != '1);
        else if (kind != 0) fills <= '0;
      end
    end
  end

  /////////////////
  // Environment //
  /////////////////
  wire quiet = !open && !busy;

  assume_flit_68b_tx_settings_stable_while_open_or_busy: assume property (
      ##1 !$stable({on, retry_on, fill_nops}) |->
      !open && $past(quiet)
  );

  // Protocol Layer keeps its offer. The data of an offer is stable, also
  // for a row from the buffer.
  wire seen_payload = rdi_offer && !rdi_trdy && kind[PAYLOAD];

  assume_flit_68b_tx_fdi_offer_stable_until_accepted: assume property (
      seen_payload |=> fdi_offer && $stable(fdi_data) || sink
  );

  assume_flit_68b_tx_replay_row_stable_until_accepted: assume property (
      rdi_offer && !rdi_trdy && kind[REPLAY] |=>
      $stable(row) && $stable(row_bad)
  );

  assume_flit_68b_tx_payload_always_allowed_without_retry: assume property (
      on && !retry_on |-> retry_may == 3'b001 && retry_run == open
  );

  assume_flit_68b_tx_new_flits_allowed_only_while_open: assume property (
    retry_run |-> open && on);

  // crc_injection proves that the mask is stable while a flit is in progress
  assume_flit_68b_tx_injection_stable_in_flit: assume property (
    !flip_free |=> $stable(flip));

  assume_flit_68b_tx_rdi_fair: assume property (s_eventually rdi_trdy || sink);

  /////////////
  // Latency //
  /////////////
  // Payload is sent in the cycle in which FDI offers it. The exceptions are the
  // beat that the format fills with the end of the last flit, and a pause.
  assert_flit_68b_tx_payload_offered_in_same_cycle: assert property (
      live && kind[PAYLOAD] |-> rdi_offer
  );

  assert_flit_68b_tx_trdy_same_cycle: assert property (
      live |-> fdi_trdy == (rdi_trdy && (waits ? held[PAYLOAD] :
        has_place && retry_run && retry_may[PAYLOAD] && !retry_may[REPLAY]))
  );

  assert_flit_68b_tx_fdi_beat_equals_rdi_payload_beat: assert property (
      fdi_beat == (rdi_beat && kind[PAYLOAD])
  );

  ///////////////////////
  // Stream boundaries //
  ///////////////////////
  assert_flit_68b_tx_rdi_offer_matches_reference: assert property (
      rdi_offer == (live && (in_stream || kind != 0))
  );

  assert_flit_68b_tx_irdy_is_valid: assert property (rdi_irdy == rdi_valid);

  assert_flit_68b_tx_offer_holds: assert property (
      rdi_offer && !rdi_trdy |=> rdi_offer || sink
  );

  // With the gate shut no beat is sent, and the stream was paused before that
  assert_flit_68b_tx_no_output_while_shut: assert property (
      quiet |-> !rdi_irdy && !rdi_valid && !in_stream
  );

  assert_flit_68b_tx_shut_held_until_opened: assert property (
    quiet |=> open || !busy);

  assert_flit_68b_tx_busy_after_open: assert property (open |=> busy);

  assert_flit_68b_tx_shut_in_time: assert property (
      !open |-> s_eventually (open || !busy)
  );

  // Length of a stream is a multiple of 256B
  assert_flit_68b_tx_stream_starts_at_chunk_start: assert property (
      live && !in_stream |-> chunk_place == 0 && first_byte == 0
  );

  //////////////////
  // Stream bytes //
  //////////////////
  // The numbers are those of the cycle in which the flit was first offered
  logic [15:0] header_picked, header_held, header;
  always_comb begin
    logic [7:0] mark;
    mark = picked[NOP] ? 8'h00 : 8'h40;
    if (pause_picked) begin
      header_picked = 16'hc010 | (retry_on ?
        retry_header(8'h00, EXPLICIT, ~last_sent) : 16'h0000);
    end else if (!retry_on) header_picked = header_sent(mark);
    else if (picked[REPLAY]) begin
      header_picked = retry_header(mark, replay_command, replay_number);
    end else if (picked[NOP]) begin
      header_picked = retry_header(mark, nop_command, nop_number);
    end else begin
      header_picked = retry_header(mark, payload_command, payload_number);
    end
  end
  always_ff @(posedge clk) if (!waits) header_held <= header_picked;
  assign header = waits ? header_held : header_picked;

  logic [8*N_BYTES-1:0] payload;
  assign payload = kind[NOP] ? '0 : kind[REPLAY] ? row : fdi_data;
  logic [8*FLIT_MESSAGE-1:0] message;
  assign message = {payload, header};
  crc_t crc;
  assign crc =
    spec_crc(message_t'(message), bytes_from_to(0, FLIT_MESSAGE));

  // Two beats with the flit or the pause at its position. The bytes in the
  // second beat wait for the next beat.
  logic [2*N_BYTES-1:0][7:0] both;
  always_comb begin
    both = '0;
    for (int f = 0; f < N_BYTES; f += FLIT68_BYTES - N_BYTES) begin
      if (int'(first_byte) == f && has_place) begin
        if (kind != 0) both[f +: FLIT68_BYTES] = {crc, message};
        if (pause) both[f +: 2] = header;
      end
    end
  end
  logic [N_BYTES-1:0][7:0] waiting;
  logic [N_BYTES-1:0] is_crc_byte;
  logic broken;

  // CRC bits that are sent inverted. For a row that was corrupted in the buffer
  // these are all bits, otherwise the bits that software requests.
  crc_t flips;
  logic [N_BYTES-1:0][7:0] wrong;
  assign flips = kind[REPLAY] && row_bad ? '1 : crc_t'(flip);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) {waiting, is_crc_byte, broken, wrong} <= '0;
    else if (!live) {waiting, is_crc_byte, broken, wrong} <= '0;
    else if (rdi_beat) begin
      waiting <= both[2*N_BYTES-1:N_BYTES];
      for (int i = 0; i < N_BYTES; i++) begin
        is_crc_byte[i] <= kind != 0 &&
          (i == int'(first_byte) + 2 || i == int'(first_byte) + 3);
      end
      for (int i = 0; i < N_BYTES; i++) begin
        wrong[i] <= kind == 0 ? '0 :
          i == int'(first_byte) + 2 ? flips[7:0] :
          i == int'(first_byte) + 3 ? flips[15:8] : '0;
      end
      broken <= kind[REPLAY] && row_bad;
    end
  end

  for (genvar i = 0; i < N_BYTES; i++) begin : g_byte
    assert_flit_68b_tx_bytes_match_reference: assert property (
        rdi_offer |->
        rdi_data[8*i +: 8] == ((waiting[i] ^ wrong[i]) | both[i])
    );

    assert_flit_68b_tx_byte_holds: assert property (
        rdi_offer && !rdi_trdy |=> $stable(rdi_data[8*i +: 8]) || sink
    );
  end

  // Row that was corrupted in the buffer must not look valid to the remote
  logic [N_BYTES-1:0] differs;
  always_comb begin
    for (int i = 0; i < N_BYTES; i++) begin
      differs[i] = is_crc_byte[i] && rdi_data[8*i +: 8] != waiting[i];
    end
  end

  assert_flit_68b_tx_injection_inverts_crc_bits: assert property (
    rdi_offer && broken |-> differs != '0);

  /////////////////////
  // Retry interface //
  /////////////////////
  assert_flit_68b_tx_starts_matches_reference: assert property (
      starts == (live && picked != 0 && !waits)
  );

  assert_flit_68b_tx_start_kind: assert property (
    starts |-> start_kind == picked);

  assert_flit_68b_tx_under_way_matches_reference: assert property (
      live |-> under_way == (waits && held != 0)
  );

  assert_flit_68b_tx_accepted_beat_matches_reference: assert property (
      beat_taken == (rdi_beat && kind != 0)
  );

  assert_flit_68b_tx_accepted_kind_matches: assert property (
      beat_taken |-> beat_kind == kind && beat_data == fdi_data
  );

  assert_flit_68b_tx_chunk_ends: assert property (
      chunk_ends == (rdi_beat && int'(chunk_place) == CHUNK_BEATS - 1)
  );

  ///////////////////////////////////
  // CRC error injection interface //
  ///////////////////////////////////
  assert_flit_68b_tx_flit_done_matches_last_beat: assert property (
      flit_done == (rdi_beat && kind != 0)
  );

  assert_flit_68b_tx_injection_allowed_only_between_flits: assert property (
      flip_free |=> !waits || held == 0
  );

  assert_flit_68b_tx_injection_allowed_when_idle: assert property (
      !waits && !(live && picked != 0) || flit_done |-> flip_free
  );

  ////////////////////////
  // Stream pause rules //
  ////////////////////////
  // A stream starts with a flit, and without Retry not with a NOP
  assert_flit_68b_tx_stream_starts_with_flit: assert property (
      rdi_offer && !in_stream |-> rdi_data[4] == 1'b0 &&
      (retry_on || rdi_data[7:6] != 2'b00)
  );

  // Replay starts at a multiple of 256B
  assert_flit_68b_tx_replay_starts_after_pause: assert property (
      starts && start_kind[REPLAY] && replay_first |->
      !in_stream && chunk_place == 0
  );

  ////////////
  // Covers //
  ////////////
  cover_flit_68b_tx_full_beat: cover property (
      live && rdi_beat && first_byte == 7'(N_BYTES) ##1
      rdi_beat && kind[PAYLOAD]
  );
  for (genvar q = 0; q < CHUNK_BEATS; q++) begin : g_pause_at
    cover_flit_68b_tx_pause: cover property (
        rdi_beat && pause && int'(chunk_place) == q ##[1:$] !in_stream && !sink
    );
  end

  cover_flit_68b_tx_pause_in_last_slot: cover property (
      rdi_beat && pause && first_byte == 7'(N_BYTES - 4)
  );

  cover_flit_68b_tx_nop_fills_gap: cover property (
      !retry_on && rdi_beat && kind[NOP] ##1 rdi_beat && kind[PAYLOAD]
  );

  cover_flit_68b_tx_replay_behind_pause: cover property (
      pausing && retry_may[REPLAY] ##1 rdi_beat && kind[REPLAY]
  );

  cover_flit_68b_tx_one_flit_injected: cover property (
      flit_done && flip == 3'b111 ##1 flit_done && flip == 0
  );

  cover_flit_68b_tx_injection_inverts_crc_bits: cover property (
    rdi_beat && broken);

  cover_flit_68b_tx_shuts_in_stream: cover property (
      in_stream && $fell(open) ##[1:$] quiet
  );

endmodule

bind Flit68TxView flit68b_tx_fv u_fv (.*);
