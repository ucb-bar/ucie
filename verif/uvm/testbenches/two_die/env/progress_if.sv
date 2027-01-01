// Counts the training steps that software has finished, so that a simulator
// script can save the run after each one
interface progress_if;
  int unsigned steps_done = 0;
endinterface
