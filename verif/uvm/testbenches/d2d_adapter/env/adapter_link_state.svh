// State of both interfaces of the Adapter, shared by all checkers that compare
// one with the other
class adapter_link_state extends uvm_object;
  logic [3:0] rdi;
  logic [3:0] fdi;
  logic [3:0] fdi_request;

  // Previous state of RDI, and the time at which each interface entered its
  // state
  logic [3:0] rdi_before;
  realtime rdi_since;
  realtime fdi_since;
  timed_condition rdi_active;
  timed_condition rdi_down;

  // Link trains or has trained, and RDI hasn't entered Active yet. RDI
  // leaves only Reset upward, so in the other states both pins are leftovers
  bit is_coming_up;

  // New link starts here, and earlier events belong to the old one.
  // Register accesses may use the link as soon as it trains, in any state of
  // RDI
  bit has_link;
  realtime link_since;

  // Last time RDI went down
  realtime went_down_at;

  // `old_link_is_over` is set when RDI went down since FDI was last in Active,
  // and FDI hasn't been in Reset since. There is no remote to agree with then,
  // even if the next link trains. `was_on_old_link` holds the value for the
  // last transition of FDI
  bit old_link_is_over;
  bit was_on_old_link;

  // "If RDI moves to a state that is of a higher priority order than the
  // current Adapter LSM, it is required for the Adapter to propagate that". So
  // FDI still has to show the state that RDI entered while FDI was held in
  // LinkError. `shows_missed_exit` is set if the last transition of FDI did
  // this
  logic [3:0] missed_exit;
  bit shows_missed_exit;

  // RDI is down and the next link doesn't train, so no message can reach the
  // remote
  timed_condition remote_is_gone;

  // Last reset was a reset of the controller alone
  bit registers_survived;

  // When the last reset began
  realtime reset_began;

  // Decision from the last visit of RDI to Active may still reach the pins
  realtime rdi_left_active;

  // Time that a decision may take to reach the pins
  realtime crossing_time;

  `uvm_object_utils(adapter_link_state)

  function new(string name = "");
    super.new(name);
    rdi_active = timed_condition::type_id::create("rdi_active");
    rdi_down = timed_condition::type_id::create("rdi_down");
    remote_is_gone = timed_condition::type_id::create("remote_is_gone");
  endfunction

  function void restart();
    rdi = StatusReset;
    fdi = StatusReset;
    fdi_request = RequestNop;
    rdi_before = StatusReset;
    rdi_since = $realtime;
    fdi_since = $realtime;
    rdi_left_active = $realtime;
    rdi_active.restart();
    rdi_down.restart();
    rdi_down.set(1);
    is_coming_up = 0;
    old_link_is_over = 0;
    was_on_old_link = 0;
    missed_exit = StatusReset;
    shows_missed_exit = 0;
    has_link = 0;
    link_since = $realtime;
    went_down_at = $realtime;
    remote_is_gone.restart();
    remote_is_gone.set(1);
  endfunction

  function void follow_rdi(layer_event item);
    if (rdi != item.now.pl_state_sts) begin
      rdi_before = rdi;
      rdi_since = $realtime;
    end
    if (is_active(rdi) && !is_active(item.now.pl_state_sts))
      rdi_left_active = $realtime;
    if (!is_link_down(rdi) && is_link_down(item.now.pl_state_sts))
      went_down_at = $realtime;
    rdi = item.now.pl_state_sts;
    if (is_active(rdi) || rdi == StatusLinkError) missed_exit = StatusReset;
    else if (fdi == StatusLinkError &&
             link_depth(rdi) > link_depth(missed_exit)) missed_exit = rdi;
    rdi_active.set(is_active(rdi));
    rdi_down.set(is_link_down(rdi));
    if (is_link_down(rdi) && fdi != StatusReset) old_link_is_over = 1;
    if (!has_link) link_since = $realtime;
    has_link = item.now.pl_inband_pres || item.now.pl_phyinrecenter;
    is_coming_up = rdi == StatusReset && (item.now.pl_phyinrecenter ||
                                           item.now.pl_inband_pres);
    remote_is_gone.set(is_link_down(rdi) && !is_coming_up);
  endfunction

  function void follow_fdi(layer_event item);
    if (fdi != item.now.pl_state_sts) begin
      fdi_since = $realtime;
      was_on_old_link = old_link_is_over;
      if (item.now.pl_state_sts == StatusReset ||
          item.now.pl_state_sts == StatusActive && !is_active(fdi))
        old_link_is_over = 0;
      note_missed_exit(item.now.pl_state_sts);
    end
    fdi = item.now.pl_state_sts;
    fdi_request = item.now.lp_state_req;

    // Next link may train in the same clock in which FDI goes down alone
    if (is_link_down(rdi) && fdi != StatusReset &&
        remote_is_gone.held_between($realtime - crossing_time, $realtime))
      old_link_is_over = 1;
  endfunction

  local function void note_missed_exit(logic [3:0] status);
    shows_missed_exit = missed_exit != StatusReset && status == missed_exit;
    if (is_active(status) || link_depth(status) >= link_depth(missed_exit))
      missed_exit = StatusReset;
  endfunction

  // True now, or at most the allowed time ago
  function bit was_rdi_in(logic [3:0] status, realtime allowed);
    return rdi == status ||
           rdi_before == status && $realtime - rdi_since <= allowed;
  endfunction

  // RDI went down since FDI entered its state, so FDI is still on the old link,
  // whatever the present state of RDI is
  function bit is_fdi_behind();
    return went_down_at >= fdi_since;
  endfunction

  // RDI is down, but the next link already trains
  function bit has_new_link();
    return is_link_down(rdi) && has_link && link_since >= went_down_at;
  endfunction

  // Remote may send these requests before a training has ended
  local function bit asks_to_leave(sideband_packet packet);
    return packet.direction == SidebandDirectionFromRemote && !packet.is_stall() &&
           packet.message inside {SidebandMsgLinkMgmtAdapter0ReqLinkReset,
                                  SidebandMsgLinkMgmtAdapter0ReqDisable};
  endfunction

  // Link behind a Retrain is lost, and RDI doesn't show it yet. The remote
  // may still complete the messages in its queue
  function bit is_lost_in_retrain();
    return rdi == StatusRetrain && !has_link;
  endfunction

  // Old link has ended and no new one trains
  function bit is_between_links();
    return is_link_down(rdi) && !has_new_link();
  endfunction

  // In this case each die completes the step alone. A request of the old link
  // has no further effect if FDI has already reached that state or a lower one
  function bit has_nothing_to_follow(state_status_e target);
    return is_between_links() &&
           (fdi == target || fdi inside {StatusDisabled, StatusLinkError});
  endfunction

  // Without a link the PHY accepts a message and drops it, and a message of an
  // old link that still arrives has no effect. Register accesses, their credits
  // and exit requests also cross a link that still trains
  function bit was_lost(sideband_packet packet);
    bit is_of_access =
        !is_message(packet.opcode) || packet.message == SidebandMsgNopCrd;
    if (asks_to_leave(packet) && is_lost_in_retrain()) return 0;
    if ((is_of_access || asks_to_leave(packet)) &&
        (has_new_link() || !is_link_down(rdi)))
      return packet.start_time < link_since;
    return rdi_down.held_between(packet.start_time, $realtime);
  endfunction
endclass
