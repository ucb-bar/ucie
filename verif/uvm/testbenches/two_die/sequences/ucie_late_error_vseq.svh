// LinkError has priority over every other state, so it has to be reached from
// LinkReset, Disabled and PMNAK as well, whichever die requests it. Afterwards
// the link has to train again without side effects.
class ucie_late_error_vseq extends ucie_link_vseq;
  typedef enum int {LateErrorFromLinkReset, LateErrorFromDisabled,
      LateErrorFromPmnak} late_error_from_e;

  localparam int      SOME_WORDS = 64;
  localparam realtime ERROR_TIME = 12us;
  localparam realtime PM_LIMIT   = 100us;

  `uvm_object_utils(ucie_late_error_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    late_error_from_e all [$];
    late_error_from_e from;
    num_words = SOME_WORDS;
    fork
      start_memories();
    join_none
    bring_up_and_check();
    from = from.first();
    repeat (from.num()) begin
      if (cfg.wants(part_name(from)))
        repeat (NUM_DIES) all.push_back(from);
      from = from.next();
    end
    all.shuffle();
    foreach (all[i]) begin
      if (!links_up()) return;
      send_traffic();
      if (all[i] == LateErrorFromPmnak) leave_pmnak($urandom_range(NUM_DIES - 1));
      else leave_down(all[i] == LateErrorFromDisabled ? LinkDownDisabled : LinkDownReset,
                      $urandom_range(NUM_DIES - 1));
      come_back();
    end
    if (links_up()) send_traffic();
  endtask

  // LinkError is requested by the Protocol Layer that took the link down, or by
  // the other one. The link is down already, so the remote needs no
  // notification.
  local task leave_down(link_down_e down, int die);
    int asks = $urandom_range(NUM_DIES - 1);
    reset_link(asks, down);
    #(DOWN_REST);
    check_states(asks, rest_state(down));
    ask_for_error(die, $sformatf("%s, where %s took the link",
                                 rest_state(down).name(),
                                 ucie_env_cfg::die_name(asks)));
  endtask

  // Link is up here, so the remote's RDI has to follow
  local task leave_pmnak(int asks);
    int             die = $urandom_range(NUM_DIES - 1);
    fdi_pm_exit_seq pm  = fdi_pm_exit_seq::type_id::create("pm");
    pm.way_out = FdiStateLinkError;
    pm.limit   = PM_LIMIT;
    fork
      pm.start(p_sequencer.fdi_sequencer[asks]);
      begin
        wait (pm.refused);
        #(DOWN_REST);
        ask_for_error(die, $sformatf("ACTIVE, after PMNAK for %s",
                                     ucie_env_cfg::die_name(asks)));
        check_states(NUM_DIES - 1 - die, FdiStateLinkError);
      end
    join
  endtask

  local task ask_for_error(int die, string where);
    ucie_protocol_seq protocol       = ucie_protocol_seq::type_id::create("protocol");
    fdi_state_e       previous_state = p_sequencer.m_fdi_monitor[die].status;
    `uvm_info("late_error", $sformatf(
      "%s requests LinkError in %s, its FDI is in %s",
      ucie_env_cfg::die_name(die), where, previous_state.name()), UVM_LOW)
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 1;
    protocol.error = 1;
    start_on(die, protocol);
    #(DOWN_REST);
    check_states(die, FdiStateLinkError);
  endtask

  local task come_back();
    #(ERROR_TIME);
    for (int i = 0; i < NUM_DIES; i++) request(i, LinkDownStays);
    #(ERROR_TIME);
    train_links(1);
    check_rate();
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 0;
    void'(check_link_up("again after LinkError"));
  endtask

  local function string part_name(late_error_from_e from);
    case (from)
      LateErrorFromLinkReset: return "from_linkreset";
      LateErrorFromDisabled: return "from_disabled";
      LateErrorFromPmnak: return "from_pmnak";
      default: return "";
    endcase
  endfunction
endclass
