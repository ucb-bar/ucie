// Takes the link down through LinkReset and Disabled, from either die, from
// both at once, and in every state of the link. Each time both dies have to
// reach the state, and the link has to come up again and transfer traffic.
class ucie_link_down_vseq extends ucie_link_vseq;
  typedef enum int {
    LinkDownStageWhileActive, LinkDownStageWhileTraining, LinkDownStageWhileRetraining,

    // No request, and software starts a training on a link that is up
    LinkDownStageStartWhileUp
  } link_down_stage_e;

  typedef struct {
    string            name;
    link_down_stage_e stage;

    // Request of each die, and the state that both have to end in
    link_down_e wanted [NUM_DIES];
    link_down_e result;

    // Training state for the request, or RESET for a random one
    ltsm_state_e ask_state;

    // Die B sends its request once FDI of die A shows LinkReset
    bit in_turn;
  } down_case_t;

  // States of a first training and of a retrain in which the request is sent
  localparam ltsm_state_e TRAINING [] = '{
    LtsmStateSbinit, LtsmStateParam, LtsmStateRepairClk, LtsmStateReversalMb, LtsmStateRepairMb,
    LtsmStateDataVref, LtsmStateTxSelfCal, LtsmStateDataTrainCenter1, LtsmStateLinkSpeed};
  localparam ltsm_state_e RETRAINING [] = '{
    LtsmStatePhyRetrain, LtsmStateTxSelfCal, LtsmStateDataTrainCenter1, LtsmStateLinkSpeed};

  localparam realtime LOOK_TIME = 10ns;
  localparam realtime HOLD_TIME = 5us;

  // Maximum time between the requests of the two dies
  localparam int      MAX_APART_NS = 200;

  // Maximum time from LinkReset on FDI of die A to the request of die B. The
  // request has to arrive while the link is still up.
  localparam int      MAX_AFTER_NS = 20;

  local down_case_t todo [$];

  `uvm_object_utils(ucie_link_down_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    choose_cases();
    fork
      start_memories();
    join_none
    bring_up_and_check();
    foreach (todo[i]) begin
      bit from_reset = todo[i].stage == LinkDownStageWhileTraining;
      if (from_reset && links_up()) hold_in_reset();
      if (!from_reset && !links_up()) bring_back(choose_start());
      if (!from_reset && !links_up()) return;
      case (todo[i].stage)
        LinkDownStageStartWhileUp: bring_back(1);
        default:        take_down(todo[i]);
      endcase
    end
    if (!links_up()) bring_back(choose_start());
    if (links_up()) send_traffic();
  endtask

  local function void choose_cases();
    add("reset_a",         LinkDownStageWhileActive,     '{LinkDownReset, LinkDownStays});
    add("reset_b",         LinkDownStageWhileActive,     '{LinkDownStays, LinkDownReset});
    add("disable_a",       LinkDownStageWhileActive,     '{LinkDownDisabled, LinkDownStays});
    add("disable_b",       LinkDownStageWhileActive,     '{LinkDownStays, LinkDownDisabled});
    add("reset_both",      LinkDownStageWhileActive,     '{LinkDownReset, LinkDownReset});
    add("disable_both",    LinkDownStageWhileActive,     '{LinkDownDisabled, LinkDownDisabled});
    add("disable_wins",    LinkDownStageWhileActive,     '{LinkDownReset, LinkDownDisabled});
    add("disable_follows", LinkDownStageWhileActive,     '{LinkDownReset, LinkDownDisabled}, 1);
    add("train_reset_a",   LinkDownStageWhileTraining,   '{LinkDownReset, LinkDownStays});
    add("train_reset_b",   LinkDownStageWhileTraining,   '{LinkDownStays, LinkDownReset});
    add("train_disable_a", LinkDownStageWhileTraining,   '{LinkDownDisabled, LinkDownStays});
    add("train_disable_b", LinkDownStageWhileTraining,   '{LinkDownStays, LinkDownDisabled});
    add("retrain_reset",   LinkDownStageWhileRetraining, '{LinkDownReset, LinkDownStays});
    add("retrain_disable", LinkDownStageWhileRetraining, '{LinkDownStays, LinkDownDisabled});
    add("start_while_up",  LinkDownStageStartWhileUp,   '{default: LinkDownStays});
    if (cfg.down_case == "") todo.shuffle();
    else keep_named_cases();
  endfunction

  // Setting lists cases in the order in which they run, separated by
  // commas. After a colon a case may contain the state for its request.
  local function void keep_named_cases();
    down_case_t all   [$] = todo;
    down_case_t found [$];
    string      names [$];
    string      parts [$];
    uvm_split_string(cfg.down_case, ",", names);
    todo.delete();
    foreach (names[i]) begin
      uvm_split_string(names[i], ":", parts);
      found = all.find(new_case) with (new_case.name == parts[0]);
      if (found.size() == 0)
        `uvm_fatal("unknown_link_down_case", {"there is no case ", parts[0]})
      if (parts.size() > 1) found[0].ask_state = state_called(parts[1]);
      todo.push_back(found[0]);
    end
  endfunction

  local function ltsm_state_e state_called(string name);
    ltsm_state_e parsed_state = LtsmStateReset;
    do begin
      if (step_name(parsed_state) == name) return parsed_state;
      parsed_state = parsed_state.next();
    end while (parsed_state != parsed_state.first());
    `uvm_fatal("unknown_link_down_case", {"there is no training state ", name})
    return LtsmStateReset;
  endfunction

  local function void add(
    string name, link_down_stage_e stage, link_down_e wanted [NUM_DIES],
    bit in_turn = 0
  );
    down_case_t new_case = '{name: name, stage: stage, wanted: wanted,
                      result: LinkDownReset, ask_state: LtsmStateReset,
                      in_turn: in_turn};
    foreach (wanted[i]) if (wanted[i] == LinkDownDisabled) new_case.result = wanted[i];
    todo.push_back(new_case);
  endfunction

  // Once no request keeps an active link down, it comes up without software. A
  // new start instead takes it into LinkError first, and then it trains. A link
  // that is down only comes back with a start. If the start has no effect, the
  // trainer reports the missing training.
  local task bring_back(bit new_start);
    int unsigned errors [NUM_DIES];
    bit          live  = in_state(LtsmStateLinkInit) || in_state(LtsmStateActive);
    bit          start = !live || new_start;
    foreach (errors[i]) begin
      errors[i] = p_sequencer.m_down_checker[i].link_errors;
      p_sequencer.m_down_checker[i].link_error_ok = start && live;
    end
    `uvm_info("link_down_case", $sformatf("the link comes back %s, it is %s",
      start ? "with a new start" : "alone", live ? "live" : "down"), UVM_LOW)
    serve_training(start ? '{default: 1'b1} : '{default: 1'b0});
    foreach (errors[i]) begin
      p_sequencer.m_down_checker[i].link_error_ok = 0;
      if (start && live && p_sequencer.m_down_checker[i].link_errors == errors[i])
        `uvm_error("link_error_missing", {"expected a LinkError from ",
          ucie_env_cfg::die_name(i), " after a start on an active link, actual none"})
    end
    check_rate();
  endtask

  local function bit choose_start();
    case (cfg.down_return)
      "alone": return 0;
      "start": return 1;
      default: return $urandom_range(1);
    endcase
  endfunction

  local task take_down(down_case_t new_case);
    int unsigned earlier [NUM_DIES];
    ltsm_state_e state;
    foreach (earlier[i])
      earlier[i] = p_sequencer.m_down_checker[i].count(new_case.result);
    `uvm_info("link_down_case", $sformatf("%s starts", new_case.name), UVM_LOW)
    case (new_case.stage)
      LinkDownStageWhileActive: begin
        send_traffic();
        ask(new_case);
        wait_down(new_case, earlier);
      end
      LinkDownStageWhileTraining:
        fork
          serve_training('{default: 1'b1});
          begin
            state = TRAINING[$urandom_range(TRAINING.size() - 1)];
            ask_in(new_case, new_case.ask_state == LtsmStateReset ? state : new_case.ask_state);
            wait_down(new_case, earlier);
          end
        join
      LinkDownStageWhileRetraining:
        fork
          serve_retrain(0, ucie_retrain_seq::type_id::create("redo"), 1);
          serve_retrain(1, ucie_retrain_seq::type_id::create("redo"), 0);
          begin
            state = RETRAINING[$urandom_range(RETRAINING.size() - 1)];
            ask_in(new_case, new_case.ask_state == LtsmStateReset ? state : new_case.ask_state);
            wait_down(new_case, earlier);
          end
        join
    endcase
    check_down(new_case);
    foreach (new_case.wanted[i]) request(i, LinkDownStays);
  endtask

  local task ask_in(down_case_t new_case, ltsm_state_e state);
    realtime start = $realtime;
    while (!in_state(state) && $realtime - start < cfg.train_limit)
      #(LOOK_TIME);
    if (!in_state(state))
      `uvm_error("unknown_link_down_case", $sformatf(
        "expected %s to send its request in %s, the link never reached it", new_case.name,
        state.name()))
    else
      `uvm_info("link_down_case", $sformatf("%s sends its request in %s", new_case.name,
                                            state.name()), UVM_LOW)
    ask(new_case);
  endtask

  local function bit in_state(ltsm_state_e state);
    foreach (cfg.log[i]) if (cfg.log[i].state() == state) return 1;
    return 0;
  endfunction

  local task ask(down_case_t new_case);
    fork begin
      foreach (new_case.wanted[i]) begin
        automatic int die = i;
        fork
          if (new_case.wanted[die] != LinkDownStays) begin
            if (new_case.in_turn && die == 1) begin
              wait (p_sequencer.m_down_checker[0].fdi_vif.state_sts === FdiStateLinkReset);
              #($urandom_range(MAX_AFTER_NS) * 1ns);
            end else begin
              #($urandom_range(MAX_APART_NS) * 1ns);
            end
            request(die, new_case.wanted[die]);
          end
        join_none
      end
      wait fork;
    end join
  endtask

  local task wait_down(down_case_t new_case, int unsigned earlier [NUM_DIES]);
    realtime start = $realtime;
    while (!all_down(new_case, earlier) && $realtime - start < cfg.train_limit)
      #(LOOK_TIME);
    if (!all_down(new_case, earlier))
      `uvm_error("down_stuck", $sformatf(
        "expected both dies in %s with %s, they are in %s and %s", new_case.result.name(),
        new_case.name, cfg.log[0].state().name(), cfg.log[1].state().name()))
    else
      `uvm_info("link_down_case", $sformatf(
        "%s, both dies in %s %0.2f us after the request", new_case.name,
        new_case.result.name(), ($realtime - start) / 1us), UVM_LOW)
  endtask

  local function bit all_down(
    down_case_t new_case, int unsigned earlier [NUM_DIES]
  );
    foreach (earlier[i])
      if (p_sequencer.m_down_checker[i].count(new_case.result) == earlier[i] &&
          !(new_case.result == LinkDownDisabled &&
            p_sequencer.m_down_checker[i].moved_on_to_disabled())) return 0;
    return 1;
  endfunction

  local task check_down(down_case_t new_case);
    foreach (new_case.wanted[i])
      start_on(i, ucie_link_down_seq::type_id::create("down"));
    #(HOLD_TIME);
    foreach (new_case.wanted[i])
      `uvm_info("link_down_case", $sformatf(
        "%s, %s sent %0d packets while the request was held", new_case.name,
        ucie_env_cfg::die_name(i), p_sequencer.m_down_checker[i].sent_since),
        UVM_LOW)
  endtask
endclass
