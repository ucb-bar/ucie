// Scoreboard of the words with a planted fault. Words arrive a clock too early,
// or it stops permanently once a link was lost.
//
// Other faults hide an error on FDI, the words after our answer to the remote's
// exit request, those that leave in a stall of RDI, or the first one on a new
// link. The last two report a word of the old link on the next one, or an
// additional word that FDI accepted before a Retrain
class faulty_data_scoreboard extends adapter_data_scoreboard;
  access_fault_e fault;
  int unsigned   moments;

  local bit is_asleep;
  local bit is_path_shut;
  local int unsigned words_hidden;

  // FDI has entered Active, and none of its words has been sent yet
  local bit is_first_word;

  // Last word that FDI accepted
  local layer_flit last_word;

  // Latest words on FDI
  typedef struct {
    layer_flit word;
    realtime   at;
  } shown_word_s;
  localparam int unsigned SHOWN_MOST = 64;
  local shown_word_s shown[$];

  `uvm_component_utils(faulty_data_scoreboard)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(access_fault_e)::get(this, "", "fault", fault))
      `uvm_fatal("no_fault", "no fault set for this checker")
  endfunction

  virtual function void note_rdi_change(logic [3:0] from, layer_event item);
    super.note_rdi_change(from, item);
    moments += words_hidden != 0 && is_active(from) &&
               link.rdi inside {StatusLinkReset, StatusDisabled};
    words_hidden = 0;
    if (fault == AccessFaultSleepsAfterLinkLoss && is_active(from) &&
        is_link_down(link.rdi)) is_asleep = 1;
  endfunction

  virtual function void note_fdi_change(logic [3:0] from, layer_event item);
    if (fault == AccessFaultLosesWordBeforeRetrain && is_active(from) &&
        link.fdi == StatusRetrain && last_word != null) begin
      moments++;
      super.note_fdi_word(last_word);
    end
    super.note_fdi_change(from, item);
    is_first_word = is_active(link.fdi) && !is_active(from);
  endfunction

  virtual function void note_rdi_word(layer_flit word);
    bit is_hidden = 0;
    if (word.direction == LayerDirectionDownward) begin
      is_hidden = fault == AccessFaultLosesLastWordsDown && rdi_is_stalled ||
                  fault == AccessFaultLosesFirstWordDown && is_first_word;
      is_first_word = 0;
    end
    words_hidden += 32'(is_hidden);
    if (!is_hidden && !is_asleep) super.note_rdi_word(word);
  endfunction

  // Path that has closed stays closed until the exit has ended
  local function bit is_lost_behind_answer(layer_flit word);
    if (word.direction != LayerDirectionUpward) return 0;
    is_path_shut = fault == AccessFaultShutsPathWithAnswer && is_held_open() ||
                   is_path_shut && has_answered();
    return is_path_shut;
  endfunction

  // Path closed with the first bit of our answer, and the stall only began
  // while the rest of the answer was being sent
  virtual function void note_message(sideband_packet packet);
    if (fault == AccessFaultShutsPathBeforeStall && packet.direction == SidebandDirectionToRemote &&
        packet.message inside {SidebandMsgLinkMgmtAdapter0RspLinkReset,
                               SidebandMsgLinkMgmtAdapter0RspDisable} &&
        !packet.is_stall()) take_back_words(packet.start_time);
    super.note_message(packet);
    is_path_shut &= has_answered();
  endfunction

  local function void take_back_words(realtime answer_began);
    while (shown.size() != 0 && shown[$].at >= answer_began) begin
      shown_word_s last = shown.pop_back();
      if (last.at >= rdi_stall_began) continue;
      upward.push_front('{last.word, last.at, 0, 0});
      is_path_shut = 1;
      moments++;
    end
  endfunction

  virtual function void note_fdi_word(layer_flit word);
    if (word.direction == LayerDirectionDownward) last_word = word;
    if (is_lost_behind_answer(word)) begin
      moments += is_held_open() && !word.has_error;
      return;
    end
    if (word.direction == LayerDirectionUpward && !word.has_error)
      shown.push_back('{word, $realtime});
    if (shown.size() > SHOWN_MOST) void'(shown.pop_front());
    if (is_asleep || fault == AccessFaultHidesLoneError && word.is_error_alone ||
        fault == AccessFaultHidesBadWord && word.has_error && !word.is_error_alone)
      moments++;
    else super.note_fdi_word(word);
    send_old_word(word);
  endfunction

  // As if the Adapter had forwarded the word. The scoreboard has already
  // dropped it by then
  local function void send_old_word(layer_flit word);
    if (fault != AccessFaultSendsOldWordOnNextLink ||
        word.direction != LayerDirectionDownward || !link.is_fdi_behind() ||
        !is_active(link.rdi)) return;
    moments++;
    super.note_rdi_word(word);
  endfunction

  protected virtual function realtime note_arrival(layer_flit word);
    if (fault == AccessFaultLosesWordBeforeRetrain && link.fdi == StatusRetrain)
      return super.note_arrival(word) - 2 * cfg.clock_period;
    if (!(fault inside {AccessFaultDelaysWordDown, AccessFaultDelaysWordUp}) ||
        word.direction != (fault == AccessFaultDelaysWordUp
                           ? LayerDirectionUpward : LayerDirectionDownward))
      return super.note_arrival(word);
    moments++;
    return super.note_arrival(word) - cfg.clock_period;
  endfunction
endclass
