// Proof helpers that relate the Link states, the parameter exchange and the
// gates. The gates take any time to answer, so the engines don't find these
// relations without help.

module adapter_flit_gates_inv
  import verif_cfg_pkg::*;
  import spec_fdi_pkg::*;
(
  input logic clk,
  input logic rst,

  // Signals of the checker
  input logic gates_wanted,
  input logic tx_gate,
  input logic tx_sink,
  input logic rx_wanted,
  input logic ready,
  input logic tx_shut,
  input logic rx_shut,
  input logic raw,

  // Signals of the Adapter
  input logic [3:0] state,
  input logic [3:0] state_q,
  input logic [2:0] exchange,
  input logic cap_sent,
  input logic resolved,
  input logic rx_req,
  input logic rx_sts,
  input logic rx_closing,
  input logic cap_queued,
  input logic stall_wanted,
  input logic [1:0] stall_state,
  input logic [1:0] fdi_stall_state,
  input logic stall_req,
  input logic drains,
  input logic busy,
  input logic parity_in_use,
  input logic clear,
  input logic owed,
  input logic told,
  input logic visited,
  input logic left_down,
  input logic rdi_stall,
  input logic ask_shut,
  input logic retrain,
  input logic agreed,
  input logic down_pending,
  input logic shown,
  input logic reset_seen,
  input logic [3:0] told_state_q,
  input logic req_sent,
  input logic req_left,
  input logic rsp_active,
  input logic rx_asked,

  // Gate still has to shut once in this Retrain
  input logic rx_flushes,
  input logic was_shut,
  input logic was_retrain,
  input logic numbers_old,
  input logic retry_on,
  input logic fdi_stall_req,
  input logic [7:0] error_clocks,
  input logic [3:0] rdi,
  input logic [3:0] rdi_q,
  input logic [3:0] rdi_before,
  input logic [3:0] rdi_seen,
  input logic active_asked,
  input logic power_asked,
  input logic [3:0] rdi_req,
  input logic link_ending,

  // Same meaning as in the checker
  input logic link_ended,
  input logic [3:0] rdi_seen_q,

  // Stall request at the pin and behind the second flop of the synchronizer
  input logic stall_pin,
  input logic stall_second,

  // Format and the Retry setting are those of the last open gates
  input logic same,
  input logic fresh,

  // Entry to LinkError is due and has priority over all other entries
  input logic error_entry,

  // Sink still accepts the rest of a flit that was cut off
  input logic cut_held,

  // Wait counters of the checker
  input int halts_for,
  input int answers_for,
  input int lets_go_for,
  input int gave_up_for,
  input logic ended
);

  function automatic logic is_down(input logic [3:0] rdi_state);
    return rdi_state inside {STS_LINKRESET, STS_DISABLED, STS_LINKERROR};
  endfunction
  function automatic logic is_entered(input logic [3:0] rdi_state);
    return is_active(rdi_state) || is_down(rdi_state) ||
      rdi_state inside {STS_RESET, STS_RETRAIN};
  endfunction
  wire active_column = is_active(state);
  wire down = is_down(state);

  // Last two states of the exchange
  wire known = exchange >= 3'd3;

  // No power state is ever entered
  wire i_state = is_entered(state) && is_entered(state_q) &&
    !(active_column && is_down(state_q));
  wire i_same_before = rdi_before == rdi_q && rdi_seen == rdi_q;

  // Exchange state of the last Link is cleared from the second clock of a
  // down state
  wire i_forgotten = !(down && state == state_q) ||
    exchange == 0 && !resolved && !cap_queued && !cap_sent;
  wire i_exchange = exchange <= 3'd4;
  wire i_known = (!known || resolved && ready) &&
    (!(active_column || state == STS_RETRAIN) || known);
  wire i_cap_sent = !((cap_queued || cap_sent) && !resolved) ||
    exchange == 3'd2;

  // Receive gate
  wire i_rx_req = (rx_req || rx_shut) && (!rx_req || rx_sts || rx_shut);
  wire i_rx_wanted = !rx_wanted || known;

  // No gate is open before the exchange has finished
  wire i_low = known || down || rx_shut && !rx_req;
  wire i_no_gate = known && !down || !tx_gate;
  wire i_ready = ready ||
    tx_shut && rx_shut && !gates_wanted && !known && !stall_req;

  // FDI stall
  wire i_rx_quiet = !(state inside {STS_LINKRESET, STS_DISABLED}) || !rx_req;
  wire fdi_stalls = fdi_stall_state inside {1, 2};
  wire i_stall_req = fdi_stall_req == fdi_stalls;
  wire i_stall_ends = active_column || !stall_wanted || fdi_stalls ||
    is_active(state_q) && (state != STS_LINKERROR || error_clocks == 0);
  wire i_no_stall_yet = !(exchange inside {1, 2}) ||
    !stall_wanted && !fdi_stalls;
  wire i_stall_over = state != STS_RESET || !fdi_stalls;

  // Request to RDI follows both states one clock later
  wire i_no_down_asked = !(rdi_req inside {REQ_LINKRESET, REQ_DISABLED}) ||
    is_down(state_q);
  wire i_not_asked = !(active_column && rdi_q != STS_ACTIVE) ||
    rdi_req == REQ_NOP && !active_asked;

  // The Adapter requests no power state, so RDI never answers with PMNAK
  wire i_no_power = !(rdi_req inside {REQ_L1, REQ_L2}) && !power_asked &&
    rdi != STS_PMNAK && rdi_q != STS_PMNAK;

  // RDI enters Reset only from a down state, Active only from Reset or Retrain,
  // and Retrain only from Active
  wire i_rdi_arc = rdi == rdi_q || (rdi == STS_RESET ? is_down(rdi_q) :
    rdi == STS_ACTIVE ? rdi_q inside {STS_RESET, STS_RETRAIN} :
    rdi != STS_RETRAIN || rdi_q == STS_ACTIVE);

  // Link has ended once RDI was in a status other than Active, PMNAK or
  // Retrain
  wire i_ending = !known || down || link_ending ||
    rdi_q inside {STS_ACTIVE, STS_PMNAK, STS_RETRAIN};
  wire i_stalled = stall_state != 2'd2 || tx_shut && !tx_gate;
  wire both_up = active_column && !link_ending && rdi == STS_ACTIVE;
  wire i_stall_holds = !(stall_state == 2'd2 && both_up) ||
    stall_req && !drains && (!raw || fdi_stall_state == 2'd2);

  // Sequence numbers restart with all gates shut
  wire i_busy = !busy || !tx_gate && !rx_wanted;
  wire i_clear = !clear || raw || !tx_sink;
  wire i_busy_ends = !(busy && known) || link_ending || down;
  wire i_cleared = !(clear || busy && !owed) || tx_shut && rx_shut;
  wire i_rx_back = rx_shut || rx_wanted || !rx_asked || busy ||
    !parity_in_use || rx_flushes;

  // Active isn't requested from RDI until the gate has shut in this Retrain
  wire i_flushed = was_retrain == (rdi_q == STS_RETRAIN) &&
    (rdi != STS_RETRAIN || rdi_q != STS_RETRAIN ||
     was_shut || rx_flushes && rdi_req != REQ_ACTIVE);
  wire i_numbers = !numbers_old || owed;

  // Format is valid on FDI before the remote can have answered the local
  // request
  wire i_told = !(is_active(state) || state == STS_RETRAIN) || told;
  wire i_reset_from = state != STS_RESET || state_q == STS_RESET ||
    is_down(state_q);
  wire i_same_state = told_state_q == state_q;
  wire asks = req_sent || req_left || rsp_active;
  wire i_no_answer = !asks || (state == STS_RESET ?
    known && state_q == STS_RESET : !(state == STS_LINKERROR && reset_seen));
  wire i_answered = rdi_q == STS_ACTIVE || !asks;
  wire i_visited = !visited || rdi_q == STS_RESET || is_down(rdi_q);

  // Link that ends in Reset takes the LSM to a down state before it can enter
  // Active
  wire i_reset_ends = !(state == STS_RESET && link_ending) || agreed ||
    is_down(rdi_q) && down_pending;
  wire i_left_down = left_down == (!down && is_down(state_q));
  wire i_ending_over = !is_down(state_q) || !link_ending;
  wire i_shown = !(state == STS_RESET && req_sent) || shown || agreed;
  wire i_told_first = !(state == STS_RESET && (req_left || rsp_active)) ||
    told || agreed;

  // Clocks of an RDI stall inside the Adapter, clocks of it with the gate shut,
  // and whether Retry has requested a Retrain
  wire stalls = !raw && rdi_stall && rdi == STS_ACTIVE;
  logic [1:0] stalls_for, shut_for;
  logic retrain_wanted;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {stalls_for, shut_for, retrain_wanted} <= '0;
    end else begin
      stalls_for <= !stalls ? '0 : stalls_for + 2'(stalls_for != '1);
      shut_for <= !(stalls && tx_shut && !tx_gate && ask_shut) ? '0 :
        shut_for + 2'(shut_for != '1);
      retrain_wanted <= retrain && rdi == STS_ACTIVE && !link_ending;
    end
  end
  wire i_stall_seen = !(stalls_for != 0 && both_up) || stall_wanted;
  wire i_halts = !(stalls && stalls_for >= 2) || !tx_gate;
  wire i_shut_for = shut_for <= stalls_for;
  wire i_acks = !(shut_for >= 1 && stall_state == 2'd3) &&
    !(shut_for >= 2 && stall_state == 2'd0) &&
    !(shut_for == 3 && stall_state != 2'd2);
  wire i_retrain = !retrain_wanted || rdi_req != REQ_ACTIVE;

  // PHY holds its stall until the acknowledge rises, and keeps it low until
  // the acknowledge falls. No more than one change is in flight. The first flop
  // samples one of the last two values, and these are copies of both.
  logic stall_new, stall_old;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) {stall_new, stall_old} <= '0;
    else {stall_new, stall_old} <= {stall_pin, stall_new};
  end
  wire [4:0] stall_way =
    {stall_pin, stall_new, stall_old, stall_second, rdi_stall};
  wire i_stall_way = !SEPARATE || (stall_state == 2'd2 ?
    stall_way inside {5'h1f, 5'h0f, 5'h07, 5'h03, 5'h01, 5'h00} :
    stall_way inside {5'h00, 5'h10, 5'h18, 5'h1c, 5'h1e, 5'h1f});
  wire i_stall_waits = stall_state != 2'd1 || rdi_stall;

  // With another format the sequence numbers restart before a gate opens. All
  // gates are shut by then, and no rest of a flit remains.
  wire i_same = same || fresh ||
    busy && !known && !stall_wanted && !stall_req;

  // Format and the Retry setting don't change while a gate still has to
  // shut
  wire i_open_same = gates_wanted || tx_shut && rx_shut || same;

  // In Active either FDI and RDI are both up or the sink is requested, so the
  // restart of the numbers waits
  wire i_not_in_active = raw || !active_column || !(clear || busy && !owed);

  // Link that has ended returns to Active only through Reset. It enters a
  // down state first.
  wire i_goes_down = !link_ending || down || agreed || error_entry ||
    is_down(rdi_q) && down_pending;

  // RDI is in Reset for some time between two Links, and the sequence numbers
  // restart there
  wire i_starts_over = fresh || busy || exchange != 3'd2 &&
    (!(exchange == 3'd1 || state == STS_RESET && !known ||
       state == STS_LINKERROR && reset_seen) ||
     is_down(rdi) || rdi == STS_RESET);
  wire i_fresh = !fresh || raw && tx_sink || !cut_held &&
    (gates_wanted ? known && !down : tx_shut && rx_shut);

  // Counters inside the Adapter trail the counters of the checker by the
  // clocks of the synchronizer. They saturate at 3.
  localparam int GETS_IN = SEPARATE ? 4 : 1;
  function automatic logic follows(input logic [1:0] inside_for, input int n);
    return int'(inside_for) >= (n > GETS_IN + 3 ? 3 : n - GETS_IN);
  endfunction
  wire i_halts_for = halts_for inside {[0:8]} &&
    (!SEPARATE || (halts_for < 1 || stall_new) &&
     (halts_for < 2 || stall_old) && (halts_for < 3 || stall_second) &&
     (halts_for < 4 || rdi_stall)) &&
    follows(stalls_for, halts_for);
  wire i_answers_for = answers_for inside {[0:8]} &&
    answers_for <= halts_for && follows(shut_for, answers_for);
  wire i_ended = (!link_ending || ended) && link_ended == link_ending &&
    rdi_seen_q == rdi_before;
  wire i_gave_up = gave_up_for inside {[0:8]} && (gave_up_for < 1 || !ended) &&
    (rdi != STS_ACTIVE ||
     (gave_up_for < 1 || retrain) && (gave_up_for < 2 || retrain_wanted));

  // Acknowledge is released once the end of the stall has passed the
  // synchronizer
  logic [2:0] over_for;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) over_for <= '0;
    else over_for <= stall_pin || stall_state != 2'd2 ? '0 : over_for + 1'b1;
  end
  wire i_lets_go_for = lets_go_for == int'(over_for);
  wire i_over_for = over_for == 0 ||
    stall_state == 2'd3 && over_for <= GETS_IN + 1 ||
    SEPARATE && stall_state == 2'd2 && over_for <= 4 && !stall_new &&
    (over_for < 2 || !stall_old) && (over_for < 3 || !stall_second) &&
    (over_for < 4 || !rdi_stall);

  assert_flit_gates_inv_synchronizers_match_reference: assert property (
    @(posedge clk) disable iff (rst)
    i_stall_way && i_stall_waits && i_same && i_open_same &&
    i_not_in_active && i_goes_down && i_starts_over && i_fresh);

  assert_flit_gates_inv_checker_waits_bounded: assert property (
    @(posedge clk) disable iff (rst)
    i_halts_for && i_answers_for && i_ended && i_gave_up && i_over_for &&
    i_lets_go_for);

  assert_flit_gates_inv_registers_match_reference: assert property (
    @(posedge clk) disable iff (rst)
    i_state && i_same_before && i_forgotten && i_exchange && i_known &&
    i_cap_sent && i_rx_req && i_rx_wanted &&
    i_low && i_no_gate && i_ready && i_rx_quiet &&
    i_stall_req && i_stall_ends && i_no_stall_yet &&
    i_stall_over && i_no_down_asked &&
    i_not_asked && i_no_power && i_rdi_arc && i_ending &&
    i_stalled && i_stall_holds && i_busy &&
    i_clear && i_busy_ends &&
    i_cleared && i_rx_back && i_flushed && i_numbers &&
    i_told && i_reset_from && i_same_state && i_no_answer &&
    i_answered && i_visited && i_reset_ends && i_left_down && i_ending_over &&
    i_shown &&
    i_told_first && i_stall_seen && i_halts && i_shut_for && i_acks &&
    i_retrain);

endmodule
