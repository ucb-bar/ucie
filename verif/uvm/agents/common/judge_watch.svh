// Checker that is disabled for a reset or a lost link and never enabled again
// would let a run pass unchecked. This component reports each disturbance to
// all checkers and checks at the end of the run that each of them is enabled
// again.
class judge_watch extends uvm_component;
  local rule_judge judges[string];
  protected int unsigned disturbances;
  protected realtime last_disturbance;

  `uvm_component_utils(judge_watch)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void start_of_simulation_phase(uvm_phase phase);
    super.start_of_simulation_phase(phase);
    find_judges(uvm_root::get());
  endfunction

  local function void find_judges(uvm_component parent);
    uvm_component children[$];
    rule_judge judge;
    parent.get_children(children);
    foreach (children[i]) begin
      if ($cast(judge, children[i]))
        judges[children[i].get_full_name()] = judge;
      find_judges(children[i]);
    end
  endfunction

  function void note_disturbance();
    disturbances++;
    last_disturbance = $realtime;
    foreach (judges[name]) judges[name].note_disturbance();
  endfunction

  // All checkers have to be enabled by the time the link is up, even if the
  // link goes down again before the run ends
  function void note_link_up();
    foreach (judges[name])
      if (judges[name].is_switched_off())
        `uvm_error("judge_off", {"expected all checkers enabled on a new link, ",
                                 "actual disabled ", name})
  endfunction

  protected virtual function bit is_link_up();
    return 1;
  endfunction

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    if (judges.size() == 0)
      `uvm_error("judges", "expected at least one checker, actual none")
    if (is_link_up()) note_link_up();
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    foreach (judges[name])
      `uvm_info("judged", $sformatf(
          "%s evaluated %0d since disturbance %0d at %0.3f ns, total %0d, link up 0b%0b",
          name, judges[name].judged_since_disturbance(), disturbances,
          last_disturbance / 1ns, judges[name].judged_in_all(), is_link_up()),
          UVM_LOW)
  endfunction
endclass
