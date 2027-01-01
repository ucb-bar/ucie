// Software withdraws its request for LinkError and starts the next training
// immediately, long before the minimum time in LinkError has ended. The die has
// to stay there for the full time, and the start must not be lost.
class ucie_early_active_vseq extends ucie_link_vseq;
  localparam int      SOME_WORDS = 64;
  localparam realtime LOOK_TIME  = 10ns;

  `uvm_object_utils(ucie_early_active_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    fork
      start_memories();
    join_none
    bring_up_and_check();
    num_words = SOME_WORDS;
    for (int die = 0; die < NUM_DIES; die++)
      if (links_up()) return_at_once(die);
  endtask

  local task return_at_once(int die);
    ucie_protocol_seq protocol = ucie_protocol_seq::type_id::create("protocol");
    realtime          start    = $realtime;
    int unsigned      earlier  = asked_early();
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 1;
    protocol.error = 1;
    start_on(die, protocol);
    while (!both_in_error() && $realtime - start < DOWN_LIMIT) #(LOOK_TIME);
    foreach (cfg.log[i]) check_states(i, FdiStateLinkError);
    request(die, LinkDownStays);
    serve_training('{default: 1'b1});
    check_rate();
    foreach (cfg.log[i]) p_sequencer.m_down_checker[i].link_error_ok = 0;
    if (check_link_up("again after an early start in LinkError"))
      send_traffic();
    if (asked_early() == earlier)
      `uvm_error("early_active_case", {"expected a request for Active long ",
        "before the time in LinkError was over, actual none"})
  endtask

  local function int unsigned asked_early();
    foreach (p_sequencer.m_stay_checker[i])
      asked_early += p_sequencer.m_stay_checker[i].asked_early();
  endfunction

  local function bit both_in_error();
    for (int i = 0; i < NUM_DIES; i++)
      if (rdi_state(i) != FdiStateLinkError ||
          p_sequencer.m_fdi_monitor[i].status != FdiStateLinkError) return 0;
    return 1;
  endfunction
endclass
