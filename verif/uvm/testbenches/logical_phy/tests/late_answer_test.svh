// Remote's last message of a state arrives shortly before the timeout of
// the state, or a random message arrives so late that only the remaining
// messages fit. The spec allows no die to end a state before the timeout, so
// the training continues
class late_answer_test extends message_fault_test;
  // The two dies don't enter a state simultaneously, which uses part of the
  // time
  localparam int unsigned HELD_LEAST = 88;
  localparam int unsigned HELD_MOST = 97;

  // For a message that other messages follow
  localparam int unsigned EARLIER_LEAST = 55;
  localparam int unsigned EARLIER_MOST = 70;

  // Remaining states, so that no state repeats before all of them were used
  // once
  local training_state_e states_left[$];

  `uvm_component_utils(late_answer_test)

  covergroup late_answers with function sample(training_state_e state);
    option.per_instance = 1;
    option.comment = "LTSM-06, responses just before the timeout";
    in_state: coverpoint state {
      bins training[] = {[StateSbInit:StateLinkInit], StatePhyRetrain};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    late_answers = new();
  endfunction

  virtual task run_stimulus();
    forbidden_percent = 0;
    super.run_stimulus();
  endtask

  protected virtual function void arm_fault(message_fault_e fault,
                                            training_state_e state);
    bit is_last = $urandom_range(1);
    spoiler.held_least = is_last ? HELD_LEAST : EARLIER_LEAST;
    spoiler.held_most = is_last ? HELD_MOST : EARLIER_MOST;
    if (is_last) spoiler.arm_last(fault, state);
    else spoiler.arm(fault, state);
    late_answers.sample(state);
  endfunction

  protected virtual function message_fault_e draw_fault(training_state_e state);
    return MessageFaultDelayed;
  endfunction

  protected virtual function training_state_e draw_state();
    if (states_left.size() == 0) begin
      foreach (spoiler.messages_in[state]) states_left.push_back(state);
      states_left.shuffle();
    end
    return states_left.pop_front();
  endfunction
endclass
