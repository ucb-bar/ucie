// Both dies have agreed on LinkReset, and the remote's Protocol Layer continues
// to Disabled. Its request may arrive just before or just after RDI enters
// LinkReset. "Remote Link partner requests entry to Disabled state through the
// relevant sideband message" leads to Disabled in any case, as the remote has
// entered it by then
class adapter_late_disable_sequence extends adapter_open_request_sequence;
  typedef enum int {
    // Request is in flight while RDI is still up
    MomentBeforeRdi,

    // In the clocks around the one in which RDI goes down
    MomentWithRdi,

    // With RDI down and FDI in LinkReset
    MomentBehindRdi,

    // With FDI just back in Reset
    MomentBehindFdi
  } moment_e;

  localparam int unsigned ROUNDS_EACH = 6;
  localparam int unsigned STAY_MOST = 60;
  localparam realtime NEVER = -1s;

  // Clocks from the end of the stall until RDI moves, so that the request can
  // fall into every clock around that
  localparam int unsigned GAP_CLOCKS = 30;
  localparam int unsigned AROUND_LEAST = 24;
  localparam int unsigned AROUND_MOST = 34;
  localparam int unsigned BEHIND_MOST = 12;

  // Clocks after which FDI must have followed
  localparam int unsigned REST_CLOCKS = 200;

  // Clocks around the state change of RDI in which either event could be
  // sampled first
  localparam int unsigned CLOSE_CLOCKS = 3;

  local realtime went_down_at;
  local realtime heard_at;

  `uvm_object_utils(adapter_late_disable_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    int unsigned percent = phy.early_release_percent;
    int unsigned least = phy.early_release_gap.minimum;
    int unsigned most = phy.early_release_gap.maximum;
    bit drops_messages = phy.drops_old_messages;
    moment_e rows[$];
    moment_e row = row.first();
    repeat (row.num()) begin
      repeat (ROUNDS_EACH) rows.push_back(row);
      situation_log::expect_one({"disable_", row.name()});
      row = row.next();
    end
    situation_log::expect_one("disable_close_to_rdi");
    rows.shuffle();
    foreach (rows[i]) begin
      settle();
      if (rows[i] == MomentWithRdi) begin
        phy.early_release_percent = 100;
        phy.early_release_gap.set_range(GAP_CLOCKS, GAP_CLOCKS);
      end

      // Request that waits in the PHY as RDI moves is delivered right after
      // that
      phy.drops_old_messages = drops_messages && rows[i] != MomentWithRdi;
      ask_late(rows[i]);
      phy.drops_old_messages = drops_messages;
      phy.early_release_percent = percent;
      phy.early_release_gap.set_range(least, most);
    end
    settle();
  endtask

  local task ask_late(moment_e moment);
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    layer_link_status fdi = p_sequencer.fdi_sequencer.link;
    `uvm_info("late_disable", moment.name(), UVM_LOW)
    listen_anew();
    slow_phy($urandom_range(STAY_MOST));

    // Protocol Layer stays in LinkReset until it gets another request
    ask_above(RequestLinkReset);
    fdi.wait_for_status(StatusLinkReset);
    heard_at = NEVER;
    fork
      begin
        wait (is_link_down(rdi.status));
        went_down_at = $realtime;
      end
    join_none
    case (moment)
      MomentBeforeRdi: wait_clocks($urandom_range(STAY_MOST));
      MomentWithRdi: begin
        wait (rdi.has_stall_ended || !is_up(rdi.status));
        wait_clocks($urandom_range(AROUND_MOST, AROUND_LEAST));
      end
      default: wait (is_link_down(rdi.status));
    endcase
    if (moment == MomentBehindFdi) begin
      ask_above(RequestActive);
      wait (fdi.status != StatusLinkReset);
    end
    if (moment inside {MomentBehindRdi, MomentBehindFdi})
      wait_clocks($urandom_range(BEHIND_MOST));

    // Around the state change the PHY already has the message, and delivers it
    // whatever RDI does
    if (is_up(rdi.status) && moment != MomentWithRdi)
      ask_remote(SidebandMsgLinkMgmtAdapter0ReqDisable, 0);
    else begin
      hand_over(SidebandMsgLinkMgmtAdapter0ReqDisable, 1);
      heard_at = $realtime;
      if (is_at(moment, rdi, fdi))
        situation_log::note({"disable_", moment.name()});
    end
    repeat (REST_CLOCKS) begin
      wait_clocks(1);
      if (!was_heard(SidebandDirectionFromRemote, SidebandMsgLinkMgmtAdapter0ReqDisable)) continue;
      heard_at = $realtime;
      if (is_at(moment, rdi, fdi))
        situation_log::note({"disable_", moment.name()});
    end
    hurry_phy();
    if (is_up(rdi.status)) wait (!is_up(rdi.status));
    wait fork;
    note_distance();
  endtask

  local function void note_distance();
    realtime distance = heard_at - went_down_at;
    if (heard_at == NEVER) return;
    `uvm_info("late_disable", $sformatf("last bit %0.0f clocks after RDI",
                                        distance / clock_period), UVM_LOW)
    if (distance > -(CLOSE_CLOCKS + 0.5) * clock_period &&
        distance < (CLOSE_CLOCKS + 0.5) * clock_period)
      situation_log::note("disable_close_to_rdi");
  endfunction

  // Evaluated as the last bit arrives
  local function bit is_at(moment_e moment, layer_link_status rdi,
                           layer_link_status fdi);
    case (moment)
      MomentBeforeRdi: return is_up(rdi.status);
      MomentWithRdi:   return 1;
      MomentBehindRdi: return is_link_down(rdi.status) &&
                         fdi.status == StatusLinkReset;

      // In Reset without a training RDI has no link that this request could
      // belong to
      default:    return rdi.status inside {StatusLinkReset, StatusDisabled}
                         && fdi.status == StatusReset;
    endcase
  endfunction
endclass
