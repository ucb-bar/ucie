// In the last case the Adapter changes the state against another request of the
// user
typedef enum int {
  RequesterUser, RequesterAdapter, RequesterBoth, RequesterAdapterAgainstUser
} asker_e;

typedef struct {
  state_status_e from;
  state_status_e to;
  asker_e        asker;
} state_move_s;

typedef state_move_s state_moves_t[$];

// Transitions of the state machine, requested by the user, by the Adapter
// or by both, with words in progress. Both sides choose random times, so one of
// them is often too late to have an effect. protocol_wish_sequence confirms the
// order at the pins.
class protocol_state_moves_sequence extends protocol_base_sequence;
  rand int unsigned moves;
  constraint a_part_of_them_c { moves inside {[8:16]}; }
  bit makes_all;

  localparam int unsigned HEAD_START_MOST = 20;
  localparam int unsigned BURST_WORDS_MOST = 8;
  localparam int unsigned STEADY_CLOCKS = 10;

  `uvm_object_utils(protocol_state_moves_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    state_moves_t all = list_moves();
    layer_config adapter = p_sequencer.fdi_sequencer.cfg;
    int unsigned usual_end = adapter.ends_itself_percent;
    all.shuffle();
    set_enables(report_enables_s'($urandom));

    // Remote may request a lower state while the link is already down
    p_sequencer.permission.obeys_when_absent = 1;

    // Each state lasts until its transition
    adapter.ends_itself_percent = 0;
    if (makes_all) moves = all.size();
    for (int unsigned i = 0; i < moves; i++) begin
      go_to(all[i].from);
      put_words_on_the_way();
      `uvm_info("move", $sformatf("%s to %s %s", all[i].from.name(),
                                  all[i].to.name(), all[i].asker.name()),
                UVM_MEDIUM)
      make_move(all[i]);
      p_sequencer.permission.set_entry(StatusActive, 1);
    end
    p_sequencer.permission.obeys_when_absent = 0;
    adapter.ends_itself_percent = usual_end;
    settle();
  endtask

  // Adapter also returns to Reset without a request, after its own reset or
  // once software has cleared the error. The user's request has no influence
  // then.
  local function state_moves_t list_moves();
    state_status_e states[$] = '{StatusReset, StatusActive, StatusRetrain,
                                 StatusLinkReset, StatusDisabled,
                                 StatusLinkError};
    foreach (states[i])
      foreach (states[k]) begin
        if (states[i] == states[k] ||
            !is_legal_transition(states[i], states[k])) continue;
        list_moves.push_back('{states[i], states[k], RequesterUser});
        list_moves.push_back('{states[i], states[k], RequesterAdapter});
        if (states[k] == StatusActive) continue;
        list_moves.push_back('{states[i], states[k], RequesterBoth});
        if (states[k] == StatusReset)
          list_moves.push_back('{states[i], states[k], RequesterAdapterAgainstUser});
      end
  endfunction

  // Remains in the state without any pending request
  protected task go_to(state_status_e status);
    clear_requests();
    p_sequencer.permission.shows_presence = 1;
    set_request(UserRequestActive, 1);
    wait_for_status(StatusActive);
    case (status)
      StatusActive: return;
      StatusRetrain: begin
        p_sequencer.permission.set_entry(StatusActive, 0);
        ask_until(UserRequestRetrain, StatusRetrain);
      end
      StatusReset: begin
        p_sequencer.permission.shows_presence = 0;
        ask_until(pick_way_down(), StatusReset);
        wait_for_steady_training();
        set_request(UserRequestActive, 0);
      end
      default: begin
        set_request(UserRequestActive, 0);
        ask_until(request_for(status), status);
      end
    endcase
  endtask

  // Adapter only trains again after a request. A level that remains from
  // the previous state ends soon.
  local task wait_for_steady_training();
    do begin
      p_sequencer.fdi_sequencer.link.wait_for_training();
      #(STEADY_CLOCKS * p_sequencer.cfg.clock_period);
    end while (!p_sequencer.fdi_sequencer.link.is_coming_up());
  endtask

  local function user_request_e pick_way_down();
    return user_request_e'($urandom_range(UserRequestLinkError, UserRequestLinkReset));
  endfunction

  protected function user_request_e request_for(state_status_e status);
    case (status)
      StatusRetrain:   return UserRequestRetrain;
      StatusLinkReset: return UserRequestLinkReset;
      StatusDisabled:  return UserRequestDisabled;
      StatusLinkError: return UserRequestLinkError;
      default:         return UserRequestActive;
    endcase
  endfunction

  // On the way through a lower state, the request ends once that state is
  // visible
  local task ask_until(user_request_e request, state_status_e status);
    set_request(request, 1);
    if (status == StatusReset)
      wait_for_status(status_after(request));
    else wait_for_status(status);
    set_request(request, 0);
    if (status == StatusReset) wait_for_status(status);
  endtask

  local function state_status_e status_after(user_request_e request);
    case (request)
      UserRequestLinkReset: return StatusLinkReset;
      UserRequestDisabled:  return StatusDisabled;
      default:              return StatusLinkError;
    endcase
  endfunction

  protected task put_words_on_the_way();
    fork
      send_words($urandom_range(BURST_WORDS_MOST, 1));
      send_adapter_words($urandom_range(BURST_WORDS_MOST, 1));
    join_none
    wait_a_little();
  endtask

  local task wait_a_little();
    #($urandom_range(HEAD_START_MOST) * 1ns);
  endtask

  local task make_move(state_move_s move);
    if (move.to == StatusReset && move.asker != RequesterUser) begin
      leave_by_itself(move);
      return;
    end
    if (move.to inside {StatusActive, StatusReset}) begin
      p_sequencer.permission.shows_presence = 1;
      p_sequencer.permission.set_entry(StatusActive, 1);
      if (move.asker == RequesterUser) set_request(UserRequestActive, 1);
      wait_for_move(move);
      return;
    end

    // State may end soon, so the wait for it starts together with the
    // requests. An Adapter may also finish a training before it responds to
    // them.
    fork
      wait_for_move(move);
      if (move.asker != RequesterAdapter) begin
        wait_a_little();
        set_request(request_for(move.to), 1);
        p_sequencer.permission.shows_presence = 1;
      end
      if (move.asker != RequesterUser) begin
        wait_a_little();
        command_adapter(move.to);
      end
    join
    set_request(request_for(move.to), 0);
  endtask

  // Request for Active occurs at about the same time, or after another
  // request. A request for Disabled alone would already end LinkReset.
  local task leave_by_itself(state_move_s move);
    user_request_e highest = move.from == StatusLinkReset ? UserRequestLinkReset
                                                           : UserRequestDisabled;
    user_request_e other = user_request_e'($urandom_range(highest,
                                                          UserRequestRetrain));
    if (move.asker == RequesterAdapterAgainstUser) begin
      set_request(other, 1);
      wait_a_little();
    end
    fork
      wait_for_move(move);
      begin
        wait_a_little();
        command_adapter(StatusReset);
      end
      if (move.asker == RequesterBoth) begin
        wait_a_little();
        set_request(UserRequestActive, 1);
      end
    join
    if (move.asker == RequesterAdapterAgainstUser) set_request(other, 0);
  endtask

  // Reset ends immediately if the link is already present
  local task wait_for_move(state_move_s move);
    if (move.to != StatusReset) wait_for_status(move.to);
    else begin
      p_sequencer.permission.shows_presence = 0;
      wait_for_status(StatusReset);
      p_sequencer.permission.shows_presence = 1;
    end
  endtask
endclass
