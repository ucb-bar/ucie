// Sideband packet with one wrong bit in its header or its data arrives at a
// die, on a link that is up or during a training. This is a fatal error, so the
// die has to report it and go to LinkError, and the packet may have no effect.
class ucie_parity_vseq extends ucie_link_vseq;
  typedef enum int {ParityPlaceInHeader, ParityPlaceInData} parity_place_e;

  // Opcode isn't changed, as another opcode would give the packet another
  // length
  localparam int          FIRST_BIT      = 5;
  localparam int          DATA_BITS      = 64;
  localparam logic [15:0] VENDOR_MESSAGE = 16'hff00;

  // Requests with a visible effect if the parity is ignored
  localparam logic [15:0] ADAPTER_RESET  = 16'h0309;
  localparam logic [15:0] PHY_RETRAIN    = 16'h010b;
  localparam logic [2:0]  ADAPTER        = 3'b101;
  localparam logic [2:0]  PHY            = 3'b110;
  localparam int          INTERNAL_ERROR = 2;
  localparam ltsm_state_e STATES []      = '{
    LtsmStateParam, LtsmStateRepairVal, LtsmStateRepairMb, LtsmStateValTrainCenter,
    LtsmStateDataTrainCenter1, LtsmStateLinkSpeed};
  localparam realtime LOOK_TIME      = 500ps;
  localparam realtime LIMIT          = 20us;
  localparam realtime TRAINING_LIMIT = 300us;

  // Longer than `link_error_min_cycles`
  localparam realtime ERROR_TIME = 12us;
  localparam int      MAX_IN_NS  = 100;
  localparam int      SOME_WORDS = 64;

  local bit followed;

  `uvm_object_utils(ucie_parity_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    ltsm_state_e states [] = STATES;
    fork
      start_memories();
    join_none
    bring_up_and_check();
    if (!links_up()) return;
    num_words = SOME_WORDS;
    if (runs("active"))
      for (int i = 0; i < 2 * NUM_DIES && links_up(); i++)
        spoil_active(i % NUM_DIES, i < NUM_DIES ? ParityPlaceInHeader : ParityPlaceInData);
    states.shuffle();
    if (runs("training"))
      foreach (states[i]) spoil_training(i % NUM_DIES, states[i],
                                         i < NUM_DIES ? ParityPlaceInData : ParityPlaceInHeader);
  endtask

  local function sb_packet wrong_packet(parity_place_e place, bit for_phy);
    logic [15:0] code;
    int          bit_at;
    wrong_packet = sb_packet::type_id::create("wrong_packet");
    code = $urandom_range(1) ? VENDOR_MESSAGE :
           for_phy ? PHY_RETRAIN : ADAPTER_RESET;
    wrong_packet.header = sb_packet::vendor_message(code, 0,
                                                    for_phy ? PHY : ADAPTER);
    if (for_phy) wrong_packet.header[sb_packet::SOURCE_BIT +: 3] = 3'b010;
    wrong_packet.data = '0;
    if (place == ParityPlaceInData) begin
      wrong_packet.header[4:0] = sb_packet::OP_MSG_DATA;
      wrong_packet.data        = {$urandom, $urandom};
    end
    wrong_packet.fix_parity();
    if (place == ParityPlaceInData) begin
      bit_at = $urandom_range(DATA_BITS);
      if (bit_at == DATA_BITS) wrong_packet.header[sb_packet::DP_BIT] ^= 1;
      else wrong_packet.data[bit_at] ^= 1;
    end else begin
      bit_at = $urandom_range(sb_packet::CP_BIT, FIRST_BIT);
      wrong_packet.header[bit_at] ^= 1;
    end
    `uvm_info("parity_error_planted", $sformatf("%s, bit %0d wrong, header 0x%0h data 0x%0h",
      place.name(), bit_at, wrong_packet.header, wrong_packet.data), UVM_LOW)
  endfunction

  local task put_on_wire(int die, sb_packet packet);
    link_agent_cfg link = cfg.link_cfg[NUM_DIES - 1 - die];
    link.wrong_by_test++;
    link.link_vif.relay_packets();
    link.link_vif.sb_extra.push_back(packet.raw());
  endtask

  local task spoil_active(int die, parity_place_e place);
    realtime start       = $realtime;
    string   description = $sformatf("%s on an active link", place.name());
    followed = 0;
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 1;
    put_on_wire(die, wrong_packet(place, $urandom_range(1)));
    while (!both_in_error() && $realtime - start < LIMIT) begin
      #(LOOK_TIME);
      check_not_followed(description);
    end
    foreach (cfg.log[i]) check_states(i, FdiStateLinkError);
    end_of(die, description);
    #(ERROR_TIME);
    serve_training('{default: 1'b1});
    check_rate();
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 0;
    if (check_link_up({"again after ", description})) send_traffic();
  endtask

  local task spoil_training(int die, ltsm_state_e state, parity_place_e place);
    string description = $sformatf("%s in %s", place.name(), state.name());
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 1;
    hold_in_reset();
    fork
      train_links(1);
      begin
        realtime start;
        int unsigned earlier = cfg.log[die].visits(state);
        start = $realtime;
        while (cfg.log[die].visits(state) == earlier &&
               $realtime - start < TRAINING_LIMIT) #(LOOK_TIME);
        if (cfg.log[die].visits(state) == earlier)
          `uvm_error("parity_case", {"the training never got to ", description})
        #($urandom_range(MAX_IN_NS) * 1ns);
        start = $realtime;
        put_on_wire(die, wrong_packet(place, 1));
        while (!(rdi_state(die) == FdiStateLinkError && both_failed()) &&
               $realtime - start < LIMIT) #(LOOK_TIME);
        check_rdi(die, FdiStateLinkError);
        check_both_failed({"with ", description});
        foreach (cfg.log[i]) cfg.log[i].taken_down = 1;
      end
    join
    end_of(die, description);
    #(ERROR_TIME);
    train_links(1);
    check_rate();
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 0;
    if (check_link_up({"again after ", description})) send_traffic();
  endtask

  // Error is logged at the die that received the packet
  local task end_of(int die, string description);
    ucie_error_status_seq errors =
      ucie_error_status_seq::type_id::create("errors");
    link_agent_cfg link = cfg.link_cfg[NUM_DIES - 1 - die];
    link.link_vif.release_packets();
    if (link.wrong_by_test != 0) begin
      link.wrong_by_test = 0;
      `uvm_error("parity_case", {"the wrong packet never arrived, ", description})
    end
    start_on(die, errors);
    cfg.log[die].uncorrectable |= errors.uncorrectable;
    if (!errors.uncorrectable[INTERNAL_ERROR])
      `uvm_error("parity_status", $sformatf(
        "expected an internal error of %s with %s, its status is %b",
        ucie_env_cfg::die_name(die), description, errors.uncorrectable))
  endtask

  // No other state may appear between Active and LinkError
  local function void check_not_followed(string description);
    for (int i = 0; i < NUM_DIES; i++) begin
      fdi_state_e shown [2] = '{rdi_state(i), p_sequencer.m_fdi_monitor[i].status};
      foreach (shown[layer])
        if (!(shown[layer] inside {FdiStateActive, FdiStateLinkError}) && !followed)
        begin
          followed = 1;
          `uvm_error("packet_with_parity_error_ignored", $sformatf(
            "expected %s to have no effect, %s went to %s", description,
            ucie_env_cfg::die_name(i), shown[layer].name()))
        end
    end
  endfunction

  local function bit both_in_error();
    for (int i = 0; i < NUM_DIES; i++)
      if (rdi_state(i) != FdiStateLinkError ||
          p_sequencer.m_fdi_monitor[i].status != FdiStateLinkError) return 0;
    return 1;
  endfunction
endclass
