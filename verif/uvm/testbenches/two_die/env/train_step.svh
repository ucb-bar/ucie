// Record of software's activity in one training step
class train_step extends uvm_object;
  ltsm_state_e state;
  realtime     start;
  string       measured = "";
  string       chosen   = "";
  string       remarks  = "";

  // Passing range on both sides of the setting, in delay steps, or -1
  int margin_left  = -1;
  int margin_right = -1;

  // Whether a setting beyond that range was tried and failed
  bit left_seen  = 0;
  bit right_seen = 0;

  `uvm_object_utils(train_step)

  function new(string name = "");
    super.new(name);
  endfunction
endclass
