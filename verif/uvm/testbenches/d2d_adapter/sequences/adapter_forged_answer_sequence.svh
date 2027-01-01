// Completions from a source that doesn't exist while a mailbox request waits,
// and late completions to requests that have timed out. Some runs leave most
// requests open until all tags are in use
class adapter_forged_answer_sequence extends adapter_base_sequence;
  // More than the number of tags, as a request without an answer keeps its tag
  localparam int unsigned ACCESSES = 90;

  // An answer resets the count of consecutive timeouts to 0
  localparam int unsigned UNANSWERED_IN_A_ROW = 6;

  bit fills_tags;
  localparam int unsigned OLD_ANSWER_PERCENT = 10;

  local unanswered_requests old;

  `uvm_object_utils(adapter_forged_answer_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    if (shows_scenes) situation_log::expect_one("answer_to_other_destination");
    old = unanswered_requests::type_id::create("old");
    settle();
    fork begin
      fork
        old.forget_with_link(p_sequencer.rdi_sequencer.link);
        begin
          for (int i = 1; i <= ACCESSES; i++) begin
            wait (layer_types_pkg::is_active(p_sequencer.rdi_sequencer.link.status));
            use_mailbox(i % UNANSWERED_IN_A_ROW == 0, fills_tags);
          end
          finish_scene("answer_to_other_destination");
        end
      join_any
      disable fork;
    end join
    settle();
  endtask

  protected virtual task play_round(string scene);
    settle();
    use_mailbox(1, 1);
  endtask

  // End of the access is random unless it is given
  local task use_mailbox(bit needs_answer, bit ending_is_given);
    forged_answer_sequence answers =
        forged_answer_sequence::type_id::create("answers");
    mailbox_access access = mailbox_access::type_id::create("access");
    start_item(access, -1, p_sequencer.mailbox_sequencer);
    if (!access.randomize() with {flaw == MailboxFlawNone; gap == 0;})
      `uvm_fatal("randomize", "mailbox access")
    if (!answers.randomize() with {
          ending_is_given -> ending == (local::needs_answer
                                            ? EndingValidAnswerFollows
                                            : EndingNothingFollows);})
      `uvm_fatal("randomize", "ending")
    answers.old = old;
    answers.needs_answer = needs_answer;
    if (fills_tags) answers.old_answer_percent = OLD_ANSWER_PERCENT;
    fork
      begin
        finish_item(access);
        answers.access_is_over = 1;
      end
      answers.start(p_sequencer, this);
    join
  endtask
endclass
