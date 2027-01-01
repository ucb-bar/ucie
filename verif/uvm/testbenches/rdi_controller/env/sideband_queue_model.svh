// Model of the PHY's sideband queue between the block and the wires. Messages
// of the training also pass through it, so an RDI message leaves the die after
// a random time. Two counters of all messages show the block when each enters
// and leaves the queue
class sideband_queue_model extends uvm_component;
  virtual sideband_parallel_if given_vif;
  virtual sideband_parallel_if to_remote_vif;
  virtual phy_control_if phy_control_vif;
  sideband_queue_config cfg;

  // Messages of the block at the time it sends them, and messages that it
  // accepts in the clock of their arrival. The remote's own stream reports both
  // later
  uvm_analysis_port #(sideband_packet) given_port;
  uvm_analysis_imp_message #(sideband_packet, sideband_queue_model) message_imp;

  typedef struct {
    bit         is_of_block;
    bit         is_answer_to_active;
    bit [127:0] packet;
  } word_s;

  local word_s waiting[$];
  local bit is_ready;
  local bit is_offered;
  local bit is_frozen;
  local bit training_is_next;
  local int unsigned words_to_add;
  local int unsigned clocks_left;

  `uvm_component_utils(sideband_queue_model)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    given_port = new("given_port", this);
    message_imp = new("message_imp", this);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual phy_control_if)::get(this, "", "vif", phy_control_vif) ||
        !uvm_config_db #(virtual sideband_parallel_if)::get(
            this, "", "given_vif", given_vif) ||
        !uvm_config_db #(virtual sideband_parallel_if)::get(
            this, "", "to_remote_vif", to_remote_vif))
      `uvm_fatal("no_interface", "an interface is missing")
  endfunction

  virtual task run_phase(uvm_phase phase);
    to_remote_vif.sender_cb.valid <= 0;
    to_remote_vif.sender_cb.packet <= 0;
    forever begin
      @(given_vif.receiver_cb);
      if (given_vif.reset !== 0) start_over();
      else begin
        send_word();
        take_word();
      end
      given_vif.receiver_cb.ready <= is_ready;
      phy_control_vif.answer_waits <= holds_answer();
    end
  endtask

  task wait_until_empty();
    wait (waiting.size() == 0);
  endtask

  local function void start_over();
    waiting.delete();
    words_to_add = 0;
    training_is_next = 0;
    is_ready = 0;
    is_offered = 0;
    to_remote_vif.sender_cb.valid <= 0;
    phy_control_vif.words_taken <= 0;
    phy_control_vif.words_left <= 0;
  endfunction

  // Before the sideband goes down the queue accepts nothing new, and its
  // remaining messages leave as usual
  function void set_frozen(bit is_frozen);
    this.is_frozen = is_frozen;
  endfunction

  // Messages of the PHY itself, added as soon as the queue has space
  function void add_words(int unsigned words);
    words_to_add = words;
  endfunction

  function bit is_empty();
    return waiting.size() == 0;
  endfunction

  // 1 if a response to an Active request hasn't left yet. The PHY's own
  // messages don't count, as in some seeds the queue always holds one
  function bit holds_answer();
    foreach (waiting[i]) if (waiting[i].is_answer_to_active) return 1;
    return 0;
  endfunction

  // 1 if this message of the block hasn't left yet
  function bit holds(sideband_msg_e message);
    foreach (waiting[i])
      if (waiting[i].is_of_block &&
          unpack(waiting[i].packet).message == message) return 1;
    return 0;
  endfunction

  // 1 if the block has a message that the queue can't accept
  function bit has_word_at_door();
    return given_vif.receiver_cb.valid === 1;
  endfunction

  local function void take_word();
    if (is_ready && given_vif.receiver_cb.valid === 1) begin
      sideband_packet packet = unpack(given_vif.receiver_cb.packet);
      push('{1, packet.message == SidebandMsgLinkMgmtRdiRspActive && !packet.is_stall(),
             given_vif.receiver_cb.packet});
      training_is_next = cfg.takes_turns;
      given_port.write(packet);
    end else if (!is_frozen && phy_control_vif.holds_training !== 1) take_training_word();
    is_ready = !is_frozen && waiting.size() < cfg.depth &&
               !(training_is_next && training_has_word()) &&
               happens(cfg.ready_percent);
  endfunction

  local function void take_training_word();
    if (cfg.takes_turns && !training_is_next && has_word_at_door()) return;
    if (words_to_add != 0 && waiting.size() < cfg.depth)
      words_to_add--;
    else if (!training_has_word() || !happens(cfg.training_word_percent))
      return;
    push('{0, 0, 0});
    training_is_next = 0;
  endfunction

  // If both alternate, the messages of the training count only among themselves
  local function bit training_has_word();
    int unsigned ahead = waiting.size();
    if (phy_control_vif.holds_training === 1 || cfg.training_word_percent == 0) return 0;
    if (!cfg.takes_turns) return ahead < cfg.training_words_most;
    ahead = 0;
    foreach (waiting[i]) if (!waiting[i].is_of_block) ahead++;
    return ahead < cfg.training_words_most &&
           waiting.size() < cfg.depth;
  endfunction

  local function void push(word_s word);
    waiting.push_back(word);
    if (waiting.size() == 1)
      clocks_left = cfg.draw_leaving_time(waiting[0].is_of_block);
    phy_control_vif.words_taken <= phy_control_vif.words_taken + 1;
  endfunction

  local function sideband_packet unpack(bit [127:0] bits);
    sideband_packet packet = sideband_packet::type_id::create("packet");
    packet.location = SidebandLocationLink;
    packet.direction = SidebandDirectionToRemote;
    packet.unpack_bits(bits[63:0],
                       carries_data(bits[4:0]) ? bits[127:64] : 0);
    packet.start_time = $realtime;
    return packet;
  endfunction

  virtual function void write_message(sideband_packet packet);
    if (packet.direction == SidebandDirectionFromRemote) given_port.write(packet);
  endfunction

  // Remote takes a message of the block from the pins. The remote of this
  // testbench ignores training messages, so they only occupy time
  local function void send_word();
    if (is_offered) begin
      if (to_remote_vif.sender_cb.ready === 1) note_departure();
    end else if (waiting.size() == 0) return;
    else if (clocks_left != 0) clocks_left--;
    else if (!waiting[0].is_of_block) note_departure();
    else begin
      is_offered = 1;
      to_remote_vif.sender_cb.valid <= 1;
      to_remote_vif.sender_cb.packet <= waiting[0].packet;
    end
  endfunction

  local function void note_departure();
    is_offered = 0;
    to_remote_vif.sender_cb.valid <= 0;
    void'(waiting.pop_front());
    phy_control_vif.words_left <= phy_control_vif.words_left + 1;
    if (waiting.size() != 0)
      clocks_left = cfg.draw_leaving_time(waiting[0].is_of_block);
  endfunction
endclass
