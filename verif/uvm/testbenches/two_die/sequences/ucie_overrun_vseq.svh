// Remote sends more register requests at once than it has credits for, up
// to one for each tag. The die may have room for all of them. Otherwise it has
// to report the overflow and take the link down. No request may be lost without
// a report.
class ucie_overrun_vseq extends ucie_training_access_vseq;
  localparam int ALL_TAGS = 32;
  localparam int ROUNDS   = 4;
  localparam int OVERFLOW = 1;

  // Far more than the time for the answers to all of them
  localparam realtime OVERRUN_TIME = 50us;
  localparam realtime ERROR_TIME   = 12us;

  // Kinds of overflow that a sideband buffer can have
  localparam logic [2:0] SIDEBAND_KINDS [] = '{3'b011, 3'b100};

  `uvm_object_utils(ucie_overrun_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    fork
      start_memories();
    join_none
    bring_up_and_check();
    if (!links_up()) return;
    use_every_way();
    for (int i = 0; i < ROUNDS && links_up(); i++) overrun(i % NUM_DIES);
    if (links_up()) send_traffic();
  endtask

  local task overrun(int die);
    reg_access_checker    chk    = p_sequencer.m_reg_checker[die];
    ucie_error_status_seq errors =
      ucie_error_status_seq::type_id::create("errors");
    ucie_status_field_seq kind   =
      ucie_status_field_seq::type_id::create("kind");
    int      remote_die = NUM_DIES - 1 - die;
    realtime earlier    = cfg.sb_queue_time;
    realtime start      = $realtime;
    bit      answered;
    cfg.sb_queue_time = earlier + ALL_TAGS * COMPLETION;
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 1;
    cfg.link_cfg[die].link_vif.relay_packets();
    for (int tag = 0; tag < ALL_TAGS; tag++) begin
      sb_packet packet = sb_packet::type_id::create("packet");
      packet.header = lessons[die][$urandom_range(LESSONS - 1)];
      packet.data   = '0;
      packet.header[sb_packet::TAG_BIT +: 5] = 5'(tag);
      packet.fix_parity();
      chk.injected.push_back(packet.header);
      cfg.link_cfg[die].link_vif.sb_extra.push_back(packet.raw());
    end
    while (!answered && rdi_state(remote_die) == FdiStateActive &&
           $realtime - start < OVERRUN_TIME) begin
      #(LOOK_TIME);
      answered = chk.injected.size() == 0 && !chk.is_busy();
    end
    cfg.link_cfg[die].link_vif.release_packets();
    kind.word  = "header_log1_hi";
    kind.field = "hl2_rx_overflow_enc";
    start_on(remote_die, kind);
    start_on(remote_die, errors);
    `uvm_info("request_overrun", $sformatf(
      "%s got %0d requests at once, %s after %0.2f us, errors %b",
      ucie_env_cfg::die_name(remote_die), ALL_TAGS, answered ? "all answered" :
      "not all answered", ($realtime - start) / 1us, errors.uncorrectable),
      UVM_LOW)
    if (answered && errors.uncorrectable != 0)
      `uvm_error("overrun_error", $sformatf(
        "expected no error of %s with every request answered, actual %b",
        ucie_env_cfg::die_name(remote_die), errors.uncorrectable))
    if (!answered) begin
      if (!errors.uncorrectable[OVERFLOW] ||
          !(kind.value inside {SIDEBAND_KINDS}))
        `uvm_error("overrun_silent", $sformatf(
          {"expected %s to answer all requests or to report an overflow of a ",
           "sideband buffer, its errors are %b and the kind is %b"},
          ucie_env_cfg::die_name(remote_die), errors.uncorrectable, kind.value))
      check_rdi(remote_die, FdiStateLinkError);
      chk.injected.delete();
      chk.forget_all(0);
      #(ERROR_TIME);
      serve_training('{default: 1'b1});
      check_rate();
    end
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 0;
    cfg.sb_queue_time = earlier;
  endtask
endclass
