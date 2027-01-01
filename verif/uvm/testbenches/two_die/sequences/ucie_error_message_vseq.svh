// Remote's Adapter sends error messages, and a credit return of zero
// credits, while the link is up. Each error has to set the status bit of its
// kind and no other. The link has to continue as long as software masks the
// errors. A fatal error that isn't masked is reported to the Protocol Layer by
// pl_trainerror, which leads to LinkError.
class ucie_error_message_vseq extends ucie_link_vseq;
  typedef enum int {ErrorKindCorrectable, ErrorKindNonFatal, ErrorKindFatal,
      ErrorKindNoCredit} error_kind_e;

  localparam int          NUM_KINDS       = 4;

  // In the order of the kinds
  localparam logic [15:0] CODES [NUM_KINDS] = '{
    16'h0900, 16'h0901, 16'h0902, 16'h0000};
  localparam int CORRECTABLE_BIT = 3;
  localparam int NON_FATAL_BIT   = 4;
  localparam int FATAL_BIT       = 3;

  // LinkError on RDI counts as an internal error as well
  localparam int         INTERNAL_BIT = 2;
  localparam int         UNMASKED     = 0;
  localparam int         MASKED       = 6'h3f;
  localparam logic [2:0] ADAPTER      = 3'b101;
  localparam realtime    PASS_TIME    = 2us;
  localparam realtime    LOOK_TIME    = 10ns;
  localparam realtime    LIMIT        = 20us;

  // Longer than `link_error_min_cycles`
  localparam realtime ERROR_TIME = 12us;
  localparam int      SOME_WORDS = 64;

  `uvm_object_utils(ucie_error_message_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    error_kind_e kinds [$];
    error_kind_e kind = kind.first();
    fork
      start_memories();
    join_none
    bring_up_and_check();
    num_words = SOME_WORDS;
    repeat (kind.num()) begin
      kinds.push_back(kind);
      kind = kind.next();
    end
    for (int die = 0; die < NUM_DIES && links_up(); die++) begin
      set_mask(die, MASKED);
      read_errors(die, 1);
      kinds.shuffle();
      foreach (kinds[i]) if (links_up()) report(die, kinds[i]);
      set_mask(die, UNMASKED);
      if (links_up()) report(die, ErrorKindNonFatal);
      if (links_up()) end_the_link(die);
    end
    if (links_up()) send_traffic();
  endtask

  local task set_mask(int die, int mask);
    ucie_error_mask_seq seq = ucie_error_mask_seq::type_id::create("seq");
    seq.mask = mask;
    start_on(die, seq);
  endtask

  local task put_on_wire(int die, error_kind_e kind);
    virtual link_if link_vif = cfg.link_cfg[NUM_DIES - 1 - die].link_vif;
    sb_packet       packet   = sb_packet::type_id::create("packet");
    packet.header = sb_packet::vendor_message(CODES[kind], '0, ADAPTER);
    packet.data   = '0;
    packet.fix_parity();
    `uvm_info("error_message", $sformatf("%s gets %s",
      ucie_env_cfg::die_name(die), kind.name()), UVM_LOW)
    link_vif.relay_packets();
    link_vif.sb_extra.push_back(packet.raw());
    #(PASS_TIME);
    link_vif.release_packets();
  endtask

  // Die goes to LinkError, and its remote has to follow
  local task end_the_link(int die);
    realtime start = $realtime;
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 1;
    put_on_wire(die, ErrorKindFatal);
    while (!both_in_error() && $realtime - start < LIMIT) #(LOOK_TIME);
    foreach (cfg.log[i]) check_states(i, FdiStateLinkError);
    read_errors(die, 0, ErrorKindFatal, 1);
    #(ERROR_TIME);
    serve_training('{default: 1'b1});
    check_rate();
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 0;
  endtask

  local function bit both_in_error();
    for (int i = 0; i < NUM_DIES; i++)
      if (rdi_state(i) != FdiStateLinkError ||
          p_sequencer.m_fdi_monitor[i].status != FdiStateLinkError) return 0;
    return 1;
  endfunction

  // Sends one message to the die, during traffic
  local task report(int die, error_kind_e kind);
    fork
      send_traffic();
      put_on_wire(die, kind);
    join
    foreach (cfg.log[i]) check_states(i, FdiStateActive);
    read_errors(die, 0, kind);
  endtask

  // Training may leave errors in the registers, which are only cleared here
  local task read_errors(
    int die, bit clear_only, error_kind_e kind = ErrorKindNoCredit, bit link_error = 0
  );
    ucie_error_status_seq errors =
      ucie_error_status_seq::type_id::create("errors");
    uvm_reg_data_t uncorrectable = '0;
    uvm_reg_data_t correctable   = '0;
    start_on(die, errors);
    if (clear_only) return;
    case (kind)
      ErrorKindCorrectable: correctable [CORRECTABLE_BIT] = 1;
      ErrorKindNonFatal:    uncorrectable [NON_FATAL_BIT] = 1;
      ErrorKindFatal:       uncorrectable [FATAL_BIT]     = 1;
      default:     ;
    endcase
    uncorrectable[INTERNAL_BIT] = link_error;
    if (errors.uncorrectable != uncorrectable ||
        errors.correctable != correctable)
      `uvm_error("error_message", $sformatf(
        {"expected uncorrectable errors %b and correctable ones %b of %s ",
         "after %s, actual %b and %b"}, 6'(uncorrectable), 5'(correctable),
        ucie_env_cfg::die_name(die), kind.name(), 6'(errors.uncorrectable),
        5'(errors.correctable)))
  endtask
endclass
