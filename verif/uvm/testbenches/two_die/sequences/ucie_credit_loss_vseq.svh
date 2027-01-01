// Ends the link while the credits for the last words of the traffic are being
// returned, and trains again. Both controllers are reset, or one Protocol Layer
// requests LinkError. The stream engine keeps its credit count over a new link,
// so the other side has fewer credits each time, down to none. Software can
// restore the counts with the credit restart, and then no word may remain
// blocked.
class ucie_credit_loss_vseq extends ucie_link_vseq;
  // More rounds than are needed to lose all credits of a die
  localparam int      ROUNDS      = 12;

  // Credits are returned within this time after the last word
  localparam realtime CREDIT_TIME = 1us;

  `uvm_object_utils(ucie_credit_loss_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    int die  = $urandom_range(NUM_DIES - 1);
    int lost = 0;
    cfg.fresh_credits = cfg.wants_only("restart");
    fork
      start_memories();
    join_none
    bring_up_and_check();
    for (int i = 0; i < ROUNDS && links_up(); i++) begin
      bit seen;
      send_traffic();
      if (stands_still()) break;
      wait_for_credits(die, seen);
      lost += seen;
      if (cfg.wants_only("error")) begin
        go_through_error(die);
      end else begin
        hold_in_reset();
        train_links(1);
      end
      void'(check_link_up($sformatf("after reset number %0d", i + 1)));
    end
    `uvm_info("credit_loss", $sformatf(
      "%0d words with credits of %s cut by a reset", lost,
      ucie_env_cfg::die_name(die)), UVM_LOW)
    if (lost == 0 && stands_still())
      `uvm_error("credit_case",
        "traffic is blocked, but no word with credits was lost before")
    if (lost < ROUNDS / 2 && !stands_still())
      `uvm_error("credit_case", $sformatf(
        "expected a word with credits in most of %0d rounds, actual %0d", ROUNDS,
        lost))
    if (!links_up()) return;
    if (stands_still()) try_to_rescue();
    else send_traffic();
  endtask

  local task go_through_error(int die);
    ucie_protocol_seq protocol = ucie_protocol_seq::type_id::create("protocol");
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 1;
    protocol.error = 1;
    start_on(die, protocol);
    #(DOWN_REST);
    request(die, LinkDownStays);
    serve_training('{default: 1'b1});
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 0;
  endtask

  // Guide requires that no request is pending when the credits are
  // restarted. This task shows the effect with pending requests, on a link that
  // is up.
  local task try_to_rescue();
    int unsigned moves [NUM_DIES];
    foreach (moves[i]) moves[i] = p_sequencer.m_flow_checker[i].score.moves();
    foreach (moves[die])
      start_on(die, ucie_fresh_credits_seq::type_id::create("credits"));

    // Blocked traffic continues, and the run may end once all of it has arrived
    begin
      int unsigned last_count, now;
      realtime     start = $realtime;
      do begin
        if ($realtime - start > cfg.traffic_limit) begin
          `uvm_error("traffic_time_limit", "words are still transferred at the time limit")
          break;
        end
        last_count = now;
        #(CREDIT_TIME);
        now = 0;
        foreach (moves[i]) now += p_sequencer.m_flow_checker[i].score.moves();
      end while (now != last_count);
    end
    foreach (moves[i])
      `uvm_info("credit_loss", $sformatf(
        "%0d transfers of words of %s after the switch, %0d still pending",
        p_sequencer.m_flow_checker[i].score.moves() - moves[i],
        ucie_env_cfg::die_name(i),
        p_sequencer.m_flow_checker[i].score.outstanding()), UVM_LOW)
  endtask

  // No other word is left to be sent, so the next word on the wires contains
  // the credits
  local task wait_for_credits(int die, output bit seen);
    virtual link_if link_vif = cfg.link_cfg[die].link_vif;
    realtime        start    = $realtime;
    longint         groups   = link_vif.valid_groups;
    while (link_vif.valid_groups == groups && $realtime - start < CREDIT_TIME)
      #(1ns);
    seen = link_vif.valid_groups != groups;
  endtask
endclass
