// PHY prevents a message from leaving, by its credits or by a wake that it
// doesn't answer. If the link fails the message is dropped. After a Retrain it
// is still sent, except for the messages of the handshake for Active, which
// starts again
class adapter_queued_message_sequence extends adapter_base_sequence;
  typedef enum int {HolderCredits, HolderWake} holder_e;
  typedef enum int {EventLinkFails, EventLinkRetrains} event_e;
  typedef enum int {ReleaseBeforeTraining, ReleaseInTraining, ReleaseAfterTraining, ReleaseInActive}
      release_e;

  localparam int unsigned ROUNDS = 10;

  // From the cause of the message to the end of the link. With the short times
  // the message is queued in the clocks in which the link ends
  localparam int unsigned SOON_MOST = 20;
  localparam int unsigned HELD_MOST = 400;
  localparam int unsigned GAP_MOST = 20;

  // From an event on RDI to the credits or the wake
  localparam int unsigned RELEASE_MOST = 60;
  localparam int unsigned RETRAIN_MOST = 2000;
  localparam int unsigned NEW_LINK_MOST = 20000;

  // From the start of Active. Everything that is ready to leave has left by
  // then
  localparam int unsigned HELD_LEAST = 20;

  // For the exchange once RDI is in Active
  localparam int unsigned EXCHANGE_MOST = 4000;

  // Set by the test. The Adapter observes its own side for this long before it
  // refuses a PM request
  adapter_register_driver registers;
  int unsigned refusal_clocks;
  sideband_link_checker link_checker;

  // Only this message is held, unless it is left undefined
  sideband_msg_e only_message = SidebandMsgUndefined;

  // One of the two messages for Active waits through a Retrain
  bit only_active_in_retrain;

  local sideband_msg_e message;
  local holder_e holder;
  local event_e happening;
  local mailbox #(sideband_packet) heard;

  `uvm_object_utils(adapter_queued_message_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    heard = p_sequencer.remote_sequencer.listen();
    if (only_active_in_retrain) begin
      situation_log::expect_one("request_held_as_link_retrains");
      situation_log::expect_one("answer_held_as_link_retrains");
    end
    repeat (ROUNDS) begin
      settle();
      choose();
      if (is_from_bring_up() || holder == HolderWake) hold_in_bring_up();
      else hold_in_active();
      wait_clocks(choose_time());
      if (happening == EventLinkFails) fail_link();
      else retrain_link();
    end
    settle();
    p_sequencer.remote_sequencer.stop_listening(heard);
  endtask

  local function void choose();
    sideband_msg_e choices[] = '{
        SidebandMsgAdvCapAdapter, SidebandMsgLinkMgmtAdapter0ReqActive,
        SidebandMsgLinkMgmtAdapter0RspActive, SidebandMsgLinkMgmtAdapter0ReqLinkReset,
        SidebandMsgLinkMgmtAdapter0RspLinkReset, SidebandMsgLinkMgmtAdapter0ReqDisable,
        SidebandMsgLinkMgmtAdapter0RspDisable, SidebandMsgLinkMgmtAdapter0RspPmnak,
        SidebandMsgParityFeatureNak};
    message = choices[$urandom_range(choices.size() - 1)];
    if (only_message != SidebandMsgUndefined) message = only_message;
    if (only_active_in_retrain)
      message = $urandom_range(1) ? SidebandMsgLinkMgmtAdapter0ReqActive
                                  : SidebandMsgLinkMgmtAdapter0RspActive;
    holder = may_wait_for_wake() && $urandom_range(1) ? HolderWake : HolderCredits;
    happening = $urandom_range(3) != 0 ? EventLinkFails : EventLinkRetrains;
    if (only_active_in_retrain) happening = EventLinkRetrains;
    `uvm_info("VendorFieldKindHeld", $sformatf("%s %s, %s", message.name(), holder.name(),
                                happening.name()), UVM_LOW)
  endfunction

  // Adapter may never withdraw its first wake, so only a message that it
  // can queue before its first message after a reset is certain to wait for one
  local function bit may_wait_for_wake();
    return message inside {SidebandMsgAdvCapAdapter, SidebandMsgLinkMgmtAdapter0ReqLinkReset,
                           SidebandMsgLinkMgmtAdapter0RspLinkReset,
                           SidebandMsgLinkMgmtAdapter0ReqDisable,
                           SidebandMsgLinkMgmtAdapter0RspDisable};
  endfunction

  local function bit is_from_bring_up();
    return message inside {SidebandMsgAdvCapAdapter, SidebandMsgLinkMgmtAdapter0ReqActive,
                           SidebandMsgLinkMgmtAdapter0RspActive};
  endfunction

  // Refusal of a PM request is only queued as this observation ends
  local function int unsigned choose_time();
    int unsigned clocks = $urandom_range($urandom_range(1) ? SOON_MOST
                                                           : HELD_MOST);
    if (message == SidebandMsgLinkMgmtAdapter0RspPmnak)
      clocks += refusal_clocks - SOON_MOST / 2;
    return clocks;
  endfunction

  local task hold_in_active();
    spend_credits();
    queue_others();
    cause_message();
  endtask

  // Ends once the cause exists. The message may take a few clocks more
  local task cause_message();
    case (message)
      SidebandMsgLinkMgmtAdapter0ReqLinkReset: ask_above(RequestLinkReset);
      SidebandMsgLinkMgmtAdapter0ReqDisable:   ask_above(RequestDisabled);
      SidebandMsgLinkMgmtAdapter0RspLinkReset:
        ask_remote(SidebandMsgLinkMgmtAdapter0ReqLinkReset, 0);
      SidebandMsgLinkMgmtAdapter0RspDisable:
        ask_remote(SidebandMsgLinkMgmtAdapter0ReqDisable, 0);
      SidebandMsgLinkMgmtAdapter0RspPmnak:
        ask_remote($urandom_range(1) ? SidebandMsgLinkMgmtAdapter0ReqL1
                                     : SidebandMsgLinkMgmtAdapter0ReqL2, 0);
      SidebandMsgParityFeatureNak: ask_for_parity();
      default: ;
    endcase
  endtask

  // Refusal that has waited since the credits ran out serves as well, as no
  // second request may follow before it has left
  local task ask_for_parity();
    if (!p_sequencer.remote_sequencer.has_open_link_request(SidebandMsgParityFeatureReq))
      ask_remote(SidebandMsgParityFeatureReq, 0);
  endtask

  // Ahead of the message, as the packet at the front may wait elsewhere in the
  // Adapter than those behind it
  local task queue_others();
    if ($urandom_range(1)) queue_access();
    if ($urandom_range(1) && message != SidebandMsgParityFeatureNak) ask_for_parity();
    wait_clocks($urandom_range(GAP_MOST));
  endtask

  // Request of software to the remote, on the testbenches that have a
  // mailbox
  local task queue_access();
    if (p_sequencer.mailbox_sequencer == null) return;
    fork
      begin
        mailbox_access access = mailbox_access::type_id::create("access");
        start_item(access, -1, p_sequencer.mailbox_sequencer);
        if (!access.randomize() with {flaw == MailboxFlawNone; gap == 0;})
          `uvm_fatal("randomize", "mailbox access")
        finish_item(access);
      end
    join_none
  endtask

  local task hold_in_bring_up();
    if (holder == HolderWake) begin
      p_sequencer.rdi_sequencer.cfg.withholds_wake = 1;
      clock_reset_vif.apply_reset();
    end else begin
      spend_credits(count_earlier());
      take_link_down();
    end

    // Our request is the only message to send then
    if (message == SidebandMsgLinkMgmtAdapter0ReqActive)
      p_sequencer.partner.withholds[SidebandMsgLinkMgmtAdapter0ReqActive] = 1;

    // Software changes the capabilities that the Adapter advertises, which
    // makes an old advertisement visible
    if (happening == EventLinkFails && $urandom_range(1))
      registers.set_raw_format(!is_offer_queued());
    if (is_offer_queued() && $urandom_range(1)) queue_access();
    ask_above(RequestActive);
    p_sequencer.rdi_sequencer.link.wait_for_status(StatusActive);
    wait_for_exchange();
    cause_message();
  endtask

  // Messages of a bring-up need a credit each, and those before the held
  // one need theirs
  local function int unsigned count_earlier();
    if (message == SidebandMsgLinkMgmtAdapter0ReqActive) return 1;
    if (message == SidebandMsgLinkMgmtAdapter0RspActive) return 2;
    return 0;
  endfunction

  // Without a wake the advertisement waits as well, whichever message follows
  // it
  local function bit is_offer_queued();
    return message == SidebandMsgAdvCapAdapter || holder == HolderWake;
  endfunction

  // As far as the cause of the message needs it. A stall may have used the
  // credit of an earlier message, and then the exchange never ends
  local task wait_for_exchange();
    fork begin
      fork
        see_exchange();
        wait_clocks(EXCHANGE_MOST);
      join_any
      disable fork;
    end join
  endtask

  local task see_exchange();
    sideband_adapter_partner partner = p_sequencer.partner;
    case (message)
      SidebandMsgAdvCapAdapter: ;
      SidebandMsgLinkMgmtAdapter0ReqActive:
        while (!partner.is_agreed()) wait_clocks(1);
      SidebandMsgLinkMgmtAdapter0RspActive:
        while (!partner.has_asked_for_active()) wait_clocks(1);
      default:
        while (!partner.has_sent_capabilities()) wait_clocks(1);
    endcase
  endtask

  local task fail_link();
    take_link_down();
    registers.set_raw_format(1);
    p_sequencer.partner.withholds.delete();
    fork
      settle();
      release_message(p_sequencer.rdi_sequencer.link);
    join
  endtask

  local task retrain_link();
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    if (rdi.status === StatusActive) begin
      if (only_active_in_retrain) note_held_message();
      command_phy(StatusRetrain);
    end
    p_sequencer.partner.withholds.delete();
    fork
      settle();
      release_message(rdi);
    join
  endtask

  // Message that this one answers or follows has occurred, and this one
  // hasn't left in this Active
  local function void note_held_message();
    realtime active_since = p_sequencer.rdi_sequencer.link.status_since;
    bit was_asked = 0;
    bit has_left = 0;
    sideband_packet packet;
    while (heard.try_get(packet)) begin
      if (packet.start_time < active_since) continue;
      has_left |= packet.direction == SidebandDirectionToRemote &&
                  packet.message == message;
      was_asked |= packet.direction == SidebandDirectionFromRemote &&
                   packet.message == SidebandMsgLinkMgmtAdapter0ReqActive;
    end
    if (has_left || $realtime - active_since < HELD_LEAST * 1ns) return;
    if (message == SidebandMsgLinkMgmtAdapter0ReqActive &&
        p_sequencer.partner.is_agreed())
      situation_log::note("request_held_as_link_retrains");
    if (message == SidebandMsgLinkMgmtAdapter0RspActive && was_asked)
      situation_log::note("answer_held_as_link_retrains");
  endfunction

  // Not before the event is visible on RDI
  local task release_message(layer_link_status rdi);
    release_e moment;
    wait (rdi.status !== StatusActive);
    if (!std::randomize(moment)) `uvm_fatal("randomize", "moment")
    if (only_active_in_retrain && $urandom_range(1)) moment = ReleaseAfterTraining;
    wait_for_moment(moment, rdi);
    wait_clocks($urandom_range(moment == ReleaseAfterTraining ? SOON_MOST
                                                        : RELEASE_MOST));
    `uvm_info("let_go", $sformatf("%s in %s", moment.name(),
                                  status_name(rdi.status)), UVM_LOW)
    link_checker.restart_response_times();
    let_go();
  endtask

  // Adapter that has an exit to request may stay in Retrain until its
  // request has left, and then no training starts. None starts either while the
  // PHY still has requests of the old link, whose credits may need the wake
  // that is withheld here
  local task wait_for_moment(release_e moment, layer_link_status rdi);
    fork begin
      fork
        case (moment)
          ReleaseInTraining: wait (rdi.is_training);

          // Credits are returned around the end of the Retrain
          ReleaseAfterTraining: begin
            wait (rdi.is_training);
            wait (!rdi.is_training);
          end
          ReleaseInActive: rdi.wait_for_status(StatusActive);
          default:         ;
        endcase
        wait_clocks(happening == EventLinkRetrains ? RETRAIN_MOST : NEW_LINK_MOST);
      join_any
      disable fork;
    end join
  endtask

  // Runs in the background, as the state may never be reached
  local task ask_above(state_request_e goal);
    fork
      begin
        state_status_e reached;
        request_state(goal, reached);
      end
    join_none
  endtask
endclass
