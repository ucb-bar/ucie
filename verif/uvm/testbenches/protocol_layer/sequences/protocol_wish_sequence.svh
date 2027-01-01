// With the last bit set, the request for Active is visible in the clock of the
// transition
typedef struct {
  state_status_e from;
  state_status_e to;
  user_wish_e    wish;
  bit            asks_with_move;
} wished_move_s;

// Every transition with every possible request of the user, and every
// combination of requests. The pins confirm which cases occurred, and the
// others are repeated.
class protocol_wish_sequence extends protocol_state_moves_sequence;
  localparam int unsigned ROUNDS_MOST = 100;

  // Time for which the user's request precedes the transition
  localparam int unsigned LEAD_MOST = 20;

  localparam int AHEAD_AT_FIRST = 3;
  localparam int unsigned NOTED_CLOCKS = 4;

  localparam int unsigned LEVEL_MOST = 8;

  localparam state_status_e GUARDED[5] = '{
      StatusActive, StatusRetrain, StatusLinkReset, StatusDisabled,
      StatusLinkError};

  // Both are indexed by the two states. The first one is the time from the
  // start of a transition to its end. The second one is the number of clocks by
  // which a request has to precede that end. This number is only correct within
  // one or two clocks, so each failed attempt changes it by one.
  local realtime ways[logic [7:0]];
  local int clocks_ahead[logic [7:0]];

  `uvm_object_utils(protocol_wish_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    wished_move_s left[$];
    layer_config adapter = p_sequencer.fdi_sequencer.cfg;
    layer_config usual;
    if (!$cast(usual, adapter.clone())) `uvm_fatal("clone", "adapter")
    list_wishes(left);
    left.shuffle();
    set_enables('1);
    p_sequencer.permission.obeys_when_absent = 1;
    adapter.ends_itself_percent = 0;
    adapter.linkreset_ends_itself_percent = 0;

    // Each transition always takes the same time
    adapter.carry_on_percent = 0;
    adapter.early_release_percent = 0;
    adapter.ready_after_stallack_most = 0;
    adapter.transition_delay.set_range(0, 0);
    adapter.training_delay.set_range(0, 0);
    for (int unsigned round = 0; round < ROUNDS_MOST; round++) begin
      wished_move_s missing[$];
      foreach (left[i]) begin
        if (!has_come(left[i])) make_wished_move(left[i]);
        if (!has_come(left[i])) missing.push_back(left[i]);
      end
      left = missing;
      if (left.size() == 0) break;
    end
    foreach (left[i])
      `uvm_error("move_missed", $sformatf(
          "expected %s to %s under %s, actual none in %0d rounds",
          left[i].from.name(), left[i].to.name(), left[i].asks_with_move ?
              "a request with the move" : left[i].wish.name(), ROUNDS_MOST))
    walk_through_requests();
    p_sequencer.permission.obeys_when_absent = 0;
    adapter.copy(usual);
    settle();
  endtask

  // No request is above LinkError, and none is below the one for Active
  local function void list_wishes(ref wished_move_s wishes[$]);
    state_status_e states[$] = '{StatusReset, StatusActive, StatusRetrain,
                                 StatusLinkReset, StatusDisabled,
                                 StatusLinkError};
    foreach (states[i])
      foreach (states[k]) begin
        if (states[i] == states[k] ||
            !is_legal_transition(states[i], states[k])) continue;
        wishes.push_back('{states[i], states[k], UserWishNone, 0});
        wishes.push_back('{states[i], states[k], UserWishThisState, 0});
        if (states[k] != StatusLinkError)
          wishes.push_back('{states[i], states[k], UserWishHigherPriorityState, 0});
        if (way_to(states[k]) != UserRequestActive)
          wishes.push_back('{states[i], states[k], UserWishLowerPriorityState, 0});
        if (states[k] == StatusReset)
          wishes.push_back('{states[i], states[k], UserWishNone, 1});
      end
  endfunction

  local function bit has_come(wished_move_s move);
    if (move.asks_with_move)
      return p_sequencer.scenes.has_asked_as_reset_came(move.from);
    return p_sequencer.scenes.has_moved(move.from, move.to, move.wish);
  endfunction

  // Adapter enters no other state meanwhile, as if the remote had requested
  // this one first
  local task make_wished_move(wished_move_s move);
    user_request_e request = pick_request(move);
    bit has_request = move.wish != UserWishNone || move.asks_with_move;
    bit is_race = move.asks_with_move || move.wish == UserWishHigherPriorityState &&
                  (request == UserRequestLinkError || move.to == StatusActive);
    logic [7:0] key = {move.from, move.to};
    bit is_timed = ways.exists(key);
    realtime request_after = is_timed ?
        ways[key] - clocks_ahead[key] * p_sequencer.cfg.clock_period : 0;
    realtime start;
    realtime way;
    bit has_moved;
    go_to(move.from);
    put_words_on_the_way();
    if (move.to != StatusActive) let_enter(move.to);
    set_request(UserRequestActive, 0);
    if (has_request && !is_race) set_request(request, 1);

    // Lead time is only reproducible if the link is idle each time
    if (is_race) rest();
    else #($urandom_range(LEAD_MOST) * 1ns);
    start = $realtime;

    // Transition may take less time than the request needs to reach the pins
    fork
      begin
        if (request_after < 0) #(-request_after);
        if (move.to != StatusActive) command_adapter(move.to);
        else begin
          p_sequencer.permission.shows_presence = 1;
          p_sequencer.permission.set_entry(StatusActive, 1);
        end
        wait_for_end_of(move);
        has_moved = p_sequencer.fdi_sequencer.link.status == move.to;
        way = $realtime - start;
      end
      if (is_race && is_timed) begin
        if (request_after > 0) #(request_after);
        set_request(request, 1);
      end
    join

    // Monitor is one or two clocks behind
    #(NOTED_CLOCKS * p_sequencer.cfg.clock_period);
    if (is_race && is_timed) begin
      // Request that is too early prevents the transition, or is visible at
      // the pins before it
      bit is_too_soon = !has_moved || move.asks_with_move &&
          p_sequencer.scenes.was_asked_before_reset_came(move.from);
      clocks_ahead[key] += is_too_soon ? -1 : 1;
    end else if (is_race && has_moved) begin
      ways[key] = way;
      clocks_ahead[key] = AHEAD_AT_FIRST;
    end
    let_enter_all();

    // Late request may still cause a transition
    if (!is_race) return;
    clear_requests();
    rest();
  endtask

  local task rest();
    #(p_sequencer.cfg.patience());
  endtask

  local function user_request_e pick_request(wished_move_s move);
    user_request_e way = way_to(move.to);
    case (move.wish)
      // LinkError has the highest priority and would compete with every
      // transition
      UserWishHigherPriorityState: return way == UserRequestDisabled ? UserRequestLinkError :
                         user_request_e'($urandom_range(UserRequestDisabled, way + 1));
      UserWishLowerPriorityState: return user_request_e'($urandom_range(way - 1));
      default:                    return way;
    endcase
  endfunction

  // State may never be reached if the request was too early
  local task wait_for_end_of(wished_move_s move);
    fork
      begin
        fork
          p_sequencer.fdi_sequencer.link.wait_for_status(move.to);
          #(p_sequencer.cfg.patience());
        join_any
        disable fork;
      end
    join
  endtask

  // Reset is excluded, as the testbench allows it only after the round trip
  local function void let_enter(state_status_e only);
    foreach (GUARDED[i])
      p_sequencer.permission.set_entry(GUARDED[i], GUARDED[i] == only);
  endfunction

  local function void let_enter_all();
    foreach (GUARDED[i]) p_sequencer.permission.set_entry(GUARDED[i], 1);
  endfunction

  // One request changes at a time, and each combination occurs once
  local task walk_through_requests();
    user_requests_t levels = 0;
    clear_requests();
    set_request(UserRequestActive, 0);
    for (int unsigned step = 1; step < 2 ** REQUESTS; step++) begin
      int unsigned changed = 0;
      #($urandom_range(LEVEL_MOST, 1) * p_sequencer.cfg.clock_period);
      while (!step[changed]) changed++;
      levels[changed] = !levels[changed];
      set_request(user_request_e'(changed), levels[changed]);
    end
    #($urandom_range(LEVEL_MOST, 1) * p_sequencer.cfg.clock_period);
  endtask
endclass
