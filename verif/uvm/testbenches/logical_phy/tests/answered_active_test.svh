// Remote's Adapter requests LinkReset or Disabled after it has responded to
// the design's Active request, while it still withholds its own request for
// Active. The link isn't up at that time. The checks are those of
// overtaken_active_test
class answered_active_test extends overtaken_active_test;
  `uvm_component_utils(answered_active_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void hold_back(bit is_held);
    env.remote.rdi.holds_active_request = is_held;
  endfunction

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    if (env.exit_answers.overtaken_answered != ROUNDS)
      `uvm_error("active_superseded", $sformatf(
          "expected %0d requests with a response, actual %0d", ROUNDS,
          env.exit_answers.overtaken_answered))
  endfunction
endclass
