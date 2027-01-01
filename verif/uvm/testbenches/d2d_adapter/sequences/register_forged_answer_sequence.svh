// Completions from a source that doesn't exist while an access of the mailbox
// waits, and late completions to requests that have timed out. Some runs leave
// most requests open until all tags are in use
class register_forged_answer_sequence extends register_base_sequence;
  // More than the number of tags, as a request without an answer keeps its tag
  localparam int unsigned ACCESSES = 90;

  // An answer resets the count of consecutive timeouts to 0
  localparam int unsigned UNANSWERED_IN_A_ROW = 6;

  bit fills_tags;
  localparam int unsigned OLD_ANSWER_PERCENT = 10;

  `uvm_object_utils(register_forged_answer_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    unanswered_requests old = unanswered_requests::type_id::create("old");
    settle();
    fork begin
      fork
        old.forget_with_link(p_sequencer.rdi_sequencer.link);
        for (int i = 1; i <= ACCESSES && !mailbox_is_stuck; i++)
          access_remote(old, i % UNANSWERED_IN_A_ROW == 0);
      join_any
      disable fork;
    end join
    if (!mailbox_is_stuck) settle();
  endtask

  local task access_remote(unanswered_requests old, bit needs_answer);
    forged_answer_sequence answers =
        forged_answer_sequence::type_id::create("answers");
    if (!answers.randomize() with {
          fills_tags -> ending == (local::needs_answer ? EndingValidAnswerFollows
                                                       : EndingNothingFollows);})
      `uvm_fatal("randomize", "ending")
    answers.old = old;
    answers.needs_answer = needs_answer;
    if (fills_tags) answers.old_answer_percent = OLD_ANSWER_PERCENT;
    wait (layer_types_pkg::is_active(p_sequencer.rdi_sequencer.link.status));
    fork
      begin
        use_mailbox(.only_good_requests(1));
        answers.access_is_over = 1;
      end
      answers.start(p_sequencer, this);
    join
  endtask
endclass
