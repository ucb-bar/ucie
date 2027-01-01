// Serial monitor reports a packet at its last bit, but the design sent it
// with the first bit. To compare both with RDI, all events except the design's
// own messages are delayed by the duration of one message on the wire. The
// design's messages then count from their first bit, and the other events from
// the time they occurred. A Domain Reset truncates the message in transmission,
// so all delayed events are then forwarded immediately, and the wires show
// which message had started. The remote's messages are forwarded with their
// errors, because the shared checkers after this class check those
class serial_message_aligner extends uvm_component;
  localparam realtime MESSAGE_TIME = 80ns;

  typedef struct {
    realtime        due;
    layer_event     change;
    sideband_packet packet;

    // Used for a new state that has to follow one of the design's messages
    sideband_msg_e wanted;
    realtime           happened_at;
    realtime           request_time;
    bit                was_already_sent;
  } held_item_s;

  cut_message_judge cut_messages;

  // Delay that the wrapper of the injected faults adds to the output
  local realtime added_delay;

  local held_item_s held[$];
  local event has_changed;

  // Messages since the last new state on RDI. For Active the remote's message
  // doesn't replace the design's own, and for the other states a message of
  // either die is sufficient
  local realtime message_receive_time[sideband_msg_e];
  local bit was_sent[sideband_msg_e];
  local realtime request_at;

  uvm_analysis_imp_packet #(sideband_packet, serial_message_aligner) packet_imp;
  uvm_analysis_imp_event #(layer_event, serial_message_aligner) event_imp;
  uvm_analysis_port #(sideband_packet) packet_port;
  uvm_analysis_port #(layer_event) event_port;

  `uvm_component_utils(serial_message_aligner)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    packet_imp = new("packet_imp", this);
    event_imp = new("event_imp", this);
    packet_port = new("packet_port", this);
    event_port = new("event_port", this);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    cut_messages = cut_message_judge::type_id::create("cut_messages", this);
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      begin
        #1ns;
        if (!uvm_config_db #(realtime)::get(this, "", "sideband_delay",
                                             added_delay))
          added_delay = 0;
        cut_messages.is_delayed = added_delay != 0;
      end
      pass_on();
    join
  endtask

  // Delay below the simulator's resolution takes no time, so the loop would
  // never end
  localparam realtime TIME_STEP = 1ps;

  // All items of the same time are forwarded together in their original order
  local task pass_on();
    forever begin
      wait (held.size() != 0);
      if (held[0].due - $realtime >= TIME_STEP) begin
        fork
          begin
            fork
              #(held[0].due - $realtime);
              @(has_changed);
            join_any
            disable fork;
          end
        join
        continue;
      end
      while (held.size() != 0 && held[0].due - $realtime < TIME_STEP) begin
        held_item_s item = held.pop_front();
        if (item.change != null) event_port.write(item.change);
        else packet_port.write(item.packet);
      end
    end
  endtask

  virtual function void write_packet(sideband_packet t);
    held_item_s item;
    if (t.direction == SidebandDirectionToRemote) begin
      if (!t.is_stall()) was_sent[t.message] = 1;
      packet_port.write(t);
      return;
    end
    message_receive_time[t.message] = $realtime;
    item.packet = t;
    hold(item);
  endfunction

  virtual function void write_event(layer_event t);
    held_item_s item;
    item.change = t;
    item.wanted = SidebandMsgUndefined;
    if (t.kind == LayerEventRequestChanged) request_at = $realtime;
    if (t.kind == LayerEventStatusChanged) begin
      note_state(t, item);
      message_receive_time.delete();
      was_sent.delete();
    end
    hold(item);
    if (t.kind == LayerEventResetStarted) begin
      judge_cut();
      message_receive_time.delete();
      was_sent.delete();
    end
  endfunction

  local function void hold(held_item_s item);
    item.happened_at = $realtime;
    item.due = $realtime + MESSAGE_TIME + added_delay;
    held.push_back(item);
  endfunction

  local function void note_state(layer_event t, ref held_item_s item);
    case (t.now.pl_state_sts)
      StatusActive:
        if (t.past.pl_state_sts != StatusActivePmnak)
          item.wanted = SidebandMsgLinkMgmtRdiRspActive;
      StatusRetrain:   item.wanted = SidebandMsgLinkMgmtRdiReqRetrain;
      StatusLinkReset: item.wanted = SidebandMsgLinkMgmtRdiReqLinkReset;
      StatusDisabled:  item.wanted = SidebandMsgLinkMgmtRdiReqDisable;
      default:         ;
    endcase
    item.was_already_sent = was_sent.exists(item.wanted);
    if (item.wanted == SidebandMsgLinkMgmtRdiRspActive) begin
      if (message_receive_time.exists(SidebandMsgLinkMgmtRdiReqActive))
        item.request_time = message_receive_time[SidebandMsgLinkMgmtRdiReqActive];
    end else begin
      item.was_already_sent |= message_receive_time.exists(item.wanted);

      // Start of a Retrain that the PHY itself initiates isn't visible
      if (t.now.lp_state_req == t.now.pl_state_sts) item.request_time = request_at;
    end
  endfunction

  // Events at different times keep their order and stay separate, with shorter
  // distances
  local function void judge_cut();
    held_item_s kept[$] = held;
    realtime last_due = held[0].due;
    realtime next_due = $realtime;
    held.delete();
    foreach (kept[i]) begin
      if (kept[i].due != last_due) next_due += 1ps;
      last_due = kept[i].due;
      kept[i].due = next_due;
      if (kept[i].change != null && kept[i].change.kind == LayerEventStatusChanged &&
          kept[i].wanted != SidebandMsgUndefined) add_cut_message(kept[i]);
      held.push_back(kept[i]);
    end
    cut_messages.forget();
    -> has_changed;
  endfunction

  // If the design's message may wait behind another one, the wires aren't
  // conclusive, and the remote's half of the rule still has to hold
  local function void add_cut_message(held_item_s state);
    held_item_s item;
    if (state.was_already_sent || was_sent.exists(state.wanted)) begin
      cut_messages.note(cut_message_judge::CutMessageAlreadyReported, state.wanted.name());
      return;
    end
    if (cut_messages.judge(state.wanted, state.request_time, state.happened_at) ==
        cut_message_judge::CutMessageNotStarted) return;
    item.packet = cut_messages.make_packet(state.wanted);
    item.due = state.due;
    held.push_back(item);
  endfunction
endclass
