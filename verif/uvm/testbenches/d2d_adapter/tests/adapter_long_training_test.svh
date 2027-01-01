// The remote requests LinkReset or Disabled in a training of more than 8 ms.
// Our late answer is a known limit, so the run fails if the answer is in time
class adapter_long_training_test extends adapter_open_request_test;
  localparam string LATE_ANSWER = "answer_late_by_known_limit";

  local late_answer_watch watch;
  local late_answer_catcher known_limit;

  `uvm_component_utils(adapter_long_training_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    watch = late_answer_watch::type_id::create("watch", this);
    watch.cfg = cfg;
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    watch.link = env.collector.link;
    env.collector.watchers.push_back(watch);
    known_limit = late_answer_catcher::type_id::create("known_limit");
    known_limit.watch = watch;
    uvm_report_cb::add(null, known_limit);
  endfunction

  protected virtual function adapter_open_request_sequence create_steps();
    adapter_long_training_sequence steps =
        adapter_long_training_sequence::type_id::create("steps");
    steps.remote_timeout = cfg.m_remote_agent_cfg.response_limit;
    return steps;
  endfunction

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    situation_log::expect_one(LATE_ANSWER);
    repeat (known_limit.reports_excused) situation_log::note(LATE_ANSWER);
  endfunction
endclass
