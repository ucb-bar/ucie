// Messages for destinations that the spec doesn't define arrive on a link that
// is up. Each has to take both dies to LinkError. The same message for an
// existing layer only has to be dropped, as the design doesn't support its
// vendor ID. The same holds for messages from undefined senders, and a request
// from such a sender must have no effect.
class ucie_destination_vseq extends ucie_link_vseq;
  localparam logic [15:0] VENDOR_MESSAGE = 16'hff00;
  localparam logic [15:0] VENDOR         = 16'h1234;
  localparam logic [2:0]  ADAPTER        = 3'b101;
  localparam logic [2:0]  PHY            = 3'b110;

  // Last one is management, which the dies of the design never negotiate
  localparam logic [2:0]  UNDEFINED []   = '{
    3'b000, 3'b001, 3'b010, 3'b011, 3'b100, 3'b111};
  localparam logic [2:0]  NOBODY []      = '{
    3'b000, 3'b100, 3'b101, 3'b110, 3'b111};

  // Requests for LinkReset and for Retrain, with the destination layer of each
  localparam logic [15:0] ADAPTER_RESET = 16'h0309;
  localparam logic [15:0] PHY_RETRAIN   = 16'h010b;

  // Uncorrectable error that the receiver has to report
  localparam int          INTERNAL_ERROR = 2;

  // Less than a chip clock, so that no state is missed
  localparam realtime LOOK_TIME = 500ps;
  localparam realtime PASS_TIME = 2us;
  localparam realtime LIMIT     = 20us;

  // Longer than `link_error_min_cycles`
  localparam realtime ERROR_TIME = 12us;
  localparam int      SOME_WORDS = 64;

  local bit followed;

  `uvm_object_utils(ucie_destination_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    logic [2:0] wrong  [] = UNDEFINED;
    logic [2:0] nobody [] = NOBODY;
    fork
      start_memories();
    join_none
    bring_up_and_check();
    num_words = SOME_WORDS;
    wrong.shuffle();
    nobody.shuffle();
    for (int die = 0; die < NUM_DIES && links_up(); die++) begin
      send_known(die, ADAPTER);
      send_known(die, PHY);
    end
    if (runs("destination"))
      foreach (wrong[i]) if (links_up())
        send_undefined(i % NUM_DIES, message(VENDOR_MESSAGE, VENDOR, wrong[i]));
    if (runs("sender"))
      foreach (nobody[i]) if (links_up())
        send_undefined($urandom_range(NUM_DIES - 1), from_nobody(nobody[i]));
  endtask

  local function sb_packet message(
    logic [15:0] code, logic [15:0] info, logic [2:0] destination
  );
    message        = sb_packet::type_id::create("message");
    message.header = sb_packet::vendor_message(code, info, destination);
    message.data   = '0;
    message.fix_parity();
  endfunction

  local function sb_packet from_nobody(logic [2:0] sender);
    randcase
      1: from_nobody = message(VENDOR_MESSAGE, VENDOR, ADAPTER);
      2: from_nobody = message(ADAPTER_RESET, 0, ADAPTER);
      2: from_nobody = message(PHY_RETRAIN, 0, PHY);
    endcase
    from_nobody.header[sb_packet::SOURCE_BIT +: 3] = sender;
    from_nobody.fix_parity();
  endfunction

  local task put_on_wire(int die, sb_packet packet);
    virtual link_if link_vif = cfg.link_cfg[die].link_vif;
    `uvm_info("destination_changed", $sformatf(
      "%s gets %s for destination %b from sender %b",
      ucie_env_cfg::die_name(NUM_DIES - 1 - die), packet.convert2string(),
      packet.header[sb_packet::DESTINATION_BIT +: 3],
      packet.header[sb_packet::SOURCE_BIT +: 3]), UVM_LOW)
    link_vif.relay_packets();
    link_vif.sb_extra.push_back(packet.raw());
  endtask

  local task send_known(int die, logic [2:0] destination);
    put_on_wire(die, message(VENDOR_MESSAGE, VENDOR, destination));
    #(PASS_TIME);
    cfg.link_cfg[die].link_vif.release_packets();
    foreach (cfg.log[i]) check_states(i, FdiStateActive);
    send_traffic();
  endtask

  local task send_undefined(int die, sb_packet packet);
    int      remote_die = NUM_DIES - 1 - die;
    realtime start      = $realtime;
    ucie_error_status_seq errors =
      ucie_error_status_seq::type_id::create("errors");
    followed = 0;
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 1;
    put_on_wire(die, packet);
    while (!both_in_error() && $realtime - start < LIMIT) begin
      #(LOOK_TIME);
      check_not_followed();
    end
    foreach (cfg.log[i]) check_states(i, FdiStateLinkError);
    check_not_answered(remote_die, start);
    cfg.link_cfg[die].link_vif.release_packets();
    start_on(remote_die, errors);
    if (!errors.uncorrectable[INTERNAL_ERROR])
      `uvm_error("destination_error", $sformatf(
        "expected an internal error of %s, its uncorrectable errors are %b",
        ucie_env_cfg::die_name(remote_die), errors.uncorrectable))
    #(ERROR_TIME);
    serve_training('{default: 1'b1});
    check_rate();
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 0;
    if (links_up()) send_traffic();
  endtask

  // No other state may appear between Active and LinkError
  local function void check_not_followed();
    for (int i = 0; i < NUM_DIES; i++) begin
      fdi_state_e shown [2] = '{rdi_state(i), p_sequencer.m_fdi_monitor[i].status};
      foreach (shown[layer])
        if (!(shown[layer] inside {FdiStateActive, FdiStateLinkError}) && !followed)
        begin
          followed = 1;
          `uvm_error("destination_followed", $sformatf(
            "expected this message to have no effect, %s went to %s",
            ucie_env_cfg::die_name(i), shown[layer].name()))
        end
    end
  endfunction

  // Answer is an effect as well, even if no state follows it
  local function void check_not_answered(int die, realtime start);
    string answers [] = '{"LinkMgmt.Adapter0.Rsp.LinkReset", "LinkMgmt.RDI.Rsp.Retrain"};
    foreach (answers[i])
      if (cfg.log[die].sent_since(answers[i], start) && !followed) begin
        followed = 1;
        `uvm_error("destination_followed", $sformatf(
          "expected this message to have no effect, %s sent %s",
          ucie_env_cfg::die_name(die), answers[i]))
      end
  endfunction

  local function bit both_in_error();
    for (int i = 0; i < NUM_DIES; i++)
      if (rdi_state(i) != FdiStateLinkError ||
          p_sequencer.m_fdi_monitor[i].status != FdiStateLinkError) return 0;
    return 1;
  endfunction
endclass
