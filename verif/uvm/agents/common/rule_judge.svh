// Functions that judge_watch needs from each checker
interface class rule_judge;
  // Called for a reset or a lost link, after which the checker has to evaluate
  // its rules again
  pure virtual function void note_disturbance();
  pure virtual function int unsigned judged_since_disturbance();
  pure virtual function int unsigned judged_in_all();

  pure virtual function bit is_switched_off();
endclass
