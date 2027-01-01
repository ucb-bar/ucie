// Consecutive waits time out, each for another reason than the last. Software
// clears the log of the last one in the clocks around the end of the next, and
// the log then has to show the new reason
class register_fresh_reason_sequence extends register_base_sequence;
  // First round of each kind measures how long it takes
  localparam int unsigned ROUNDS = 12;
  localparam int FIRST_OFFSET = -9;
  localparam int LAST_OFFSET = 3;
  localparam realtime LOGGING_TIME = 1us;
  localparam realtime PATIENCE_FOR_END = 60us;

  // Set by the test
  virtual rdi_if rdi_vif;
  realtime clock_period;

  // From the start of a wait to lp_linkerror
  local realtime lengths[sideband_msg_e];
  local int offsets[$];
  local realtime ended_at;
  local realtime cleared_at;

  `uvm_object_utils(register_fresh_reason_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    sideband_msg_e missing = $urandom_range(1)
        ? SidebandMsgAdvCapAdapter : SidebandMsgLinkMgmtAdapter0RspActive;
    situation_log::expect_one("timeout_meets_clear");
    for (int offset = FIRST_OFFSET; offset <= LAST_OFFSET; offset++)
      offsets.push_back(offset);
    offsets.shuffle();
    settle();
    mask_all_errors();
    repeat (ROUNDS) begin
      give_up(missing);
      look();
      missing = missing == SidebandMsgAdvCapAdapter ? SidebandMsgLinkMgmtAdapter0RspActive
                                          : SidebandMsgAdvCapAdapter;
    end
    settle();
  endtask

  local task give_up(sideband_msg_e missing);
    p_sequencer.partner.withholds[missing] = 1;
    take_link_down();
    fork
      settle();
      begin
        realtime started;
        wait_for_start(missing);
        started = $realtime;
        fork
          if (lengths.exists(missing)) clear_at(started + lengths[missing]);
          wait_for_end();
        join
        if (lengths.exists(missing)) note_distance();
        lengths[missing] = ended_at - started;
        p_sequencer.partner.withholds[missing] = 0;
      end
    join
  endtask

  // Exchange begins with the link, and the other wait with our own request
  local task wait_for_start(sideband_msg_e missing);
    mailbox #(sideband_packet) heard;
    sideband_packet packet;
    if (missing == SidebandMsgAdvCapAdapter) begin
      p_sequencer.rdi_sequencer.link.wait_for_status(StatusActive);
      return;
    end
    heard = p_sequencer.remote_sequencer.listen();
    do heard.get(packet);
    while (packet.direction == SidebandDirectionFromRemote ||
           packet.message != SidebandMsgLinkMgmtAdapter0ReqActive);
    p_sequencer.remote_sequencer.stop_listening(heard);
  endtask

  local task wait_for_end();
    realtime since = $realtime;
    do @(rdi_vif.monitor_cb);
    while (rdi_vif.monitor_cb.pins.lp_linkerror !== 1 &&
           $realtime - since < PATIENCE_FOR_END);
    ended_at = $realtime;
  endtask

  local task clear_at(realtime moment);
    word_t errors = ALL_ERRORS;
    #(moment + offsets.pop_front() * clock_period - $realtime);
    access(1, model.uncorrectable_status.get_address(), errors);
    cleared_at = $realtime;
  endtask

  local function void note_distance();
    int clocks = int'((cleared_at - ended_at) / clock_period);
    `uvm_info("cleared", $sformatf("%0d clocks after the pin", clocks), UVM_LOW)
    if (clocks inside {[FIRST_OFFSET:-FIRST_OFFSET]})
      situation_log::note("timeout_meets_clear");
  endfunction

  local task look();
    word_t word;
    #LOGGING_TIME;
    access(0, model.uncorrectable_status.get_address(), word);
    access(0, model.header_log_2.get_address(), word);
    `uvm_info("look", $sformatf("Header Log 2 0x%0h", word), UVM_LOW)
  endtask
endclass
