// Changes the capabilities of one die on the wires. Without a common protocol
// or format, and with a Retimer, which the design refuses, no link may come up
// and the Adapter has to report the reason. Capabilities that the design
// doesn't have, and reserved bits, may have no effect.
class ucie_other_offer_vseq extends ucie_link_vseq;
  typedef enum int {RemoteOfferNoRawFormat, RemoteOfferNoStreaming, RemoteOfferRetimer,
      RemoteOfferMore} remote_offer_e;

  localparam realtime LOOK_TIME  = 10ns;

  // Exchange takes far less time than this
  localparam realtime WATCH_TIME = 20us;
  localparam int      SOME_WORDS = 64;
  localparam int      ROUNDS     = 2;

  localparam logic [15:0] OFFER = 16'h0100;

  localparam int RAW_FORMAT  = 0;
  localparam int STREAMING   = 4;
  localparam int IS_RETIMER  = 11;
  localparam int CREDITS     = 12;
  localparam int NUM_CREDITS = 9;

  // Other protocols and formats, Retry and all reserved bits. The bits for a
  // port of PCIe or CXL stay as they are.
  localparam bit [63:0] OTHERS = 64'hffff_ffff_ff80_062e;

  // Status code for no valid protocol or format
  localparam int NO_COMMON = 5;

  `uvm_object_utils(ucie_other_offer_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    remote_offer_e offers [$];
    remote_offer_e offer;
    fork
      start_memories();
    join_none
    bring_up_and_check();
    if (!links_up()) return;
    num_words = SOME_WORDS;
    offer = offer.first();
    repeat (offer.num()) begin
      if (runs(part_name(offer))) repeat (ROUNDS) offers.push_back(offer);
      offer = offer.next();
    end
    offers.shuffle();
    foreach (offers[i]) train_with(offers[i], $urandom_range(NUM_DIES - 1));

    // Change may have no lasting effect
    hold_in_reset();
    train_links(1);
    check_link("its own capabilities again");
  endtask

  local task train_with(remote_offer_e offer, int die);
    virtual link_if link_vif    = cfg.link_cfg[die].link_vif;
    bit [63:0]      wanted      = change(offer, cfg.log[die].last_offer);
    string          description = $sformatf("%s of %s, %h", offer.name(),
                                       ucie_env_cfg::die_name(die), wanted);
    `uvm_info("capability_offer", description, UVM_LOW)
    hold_in_reset();
    foreach (cfg.log[i])
      p_sequencer.m_down_checker[i].link_error_ok = offer != RemoteOfferMore;
    cfg.log[die].offer_changed = 1;
    put_in(link_vif, cfg.log[die].last_offer ^ wanted);
    fork
      train_links(1);
      if (offer != RemoteOfferMore) begin
        watch(NUM_DIES - 1 - die, description);
        foreach (cfg.log[i]) cfg.log[i].taken_down = 1;
      end
    join
    if (link_vif.sb_edits_asked != link_vif.sb_edits_made)
      `uvm_error("offer_case",
        {"expected an offer to change, actual none, ", description})
    cfg.log[die].offer_changed = 0;
    if (offer == RemoteOfferMore) check_link(description);
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 0;
  endtask

  local function bit [63:0] change(remote_offer_e offer, bit [63:0] local_offer);
    bit [63:0] others = {$urandom, $urandom} & OTHERS;
    change = local_offer;
    case (offer)
      RemoteOfferNoRawFormat: change [RAW_FORMAT] = 0;
      RemoteOfferNoStreaming: change [STREAMING]  = 0;
      RemoteOfferRetimer: begin
        change[IS_RETIMER]              = 1;
        change[CREDITS +: NUM_CREDITS] = $urandom_range(511, 1);
      end
      default: change |= others;
    endcase
  endfunction

  local function void put_in(virtual link_if link_vif, bit [63:0] flips);
    sb_edit_t edit = '0;
    edit.match                   = sb_packet::match_message(sb_packet::OP_MSG_DATA, OFFER);
    edit.care                    = sb_packet::message_bits();
    edit.data_flip               = flips;
    edit.flip[sb_packet::DP_BIT] = ^flips;
    link_vif.edit_packet(edit);
  endfunction

  // Die that receives the capabilities has to detect it, and neither may
  // have a link
  local task watch(int die, string description);
    ucie_error_status_seq errors =
      ucie_error_status_seq::type_id::create("errors");
    ucie_status_seq status;
    virtual link_if link_vif = cfg.link_cfg[NUM_DIES - 1 - die].link_vif;
    realtime        start    = $realtime;
    while (link_vif.sb_edits_asked != link_vif.sb_edits_made &&
           $realtime - start < cfg.train_limit) #(LOOK_TIME);
    #(WATCH_TIME);
    foreach (cfg.log[i]) begin
      status = ucie_status_seq::type_id::create("status");
      start_on(i, status);
      if (status.link_status)
        `uvm_error("offer_link", $sformatf("expected no link in %s with %s",
                                      ucie_env_cfg::die_name(i), description))
    end
    start_on(die, errors);
    `uvm_info("capability_offer", $sformatf("%s logs the uncorrectable errors 0x%0h",
                                 ucie_env_cfg::die_name(die),
                                 errors.uncorrectable), UVM_LOW)
    if (!errors.uncorrectable[NO_COMMON])
      `uvm_error("invalid_exchange_logged", $sformatf(
        "expected %s to log an invalid exchange with %s, its errors are 0x%0h",
        ucie_env_cfg::die_name(die), description, errors.uncorrectable))
  endtask

  local task check_link(string description);
    check_rate();
    if (check_link_up({"with ", description})) send_traffic();
  endtask

  local function string part_name(remote_offer_e offer);
    case (offer)
      RemoteOfferNoRawFormat: return "no_raw_format";
      RemoteOfferNoStreaming: return "no_streaming";
      RemoteOfferRetimer: return "retimer";
      RemoteOfferMore: return "more";
      default: return "";
    endcase
  endfunction
endclass
