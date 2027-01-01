// Condition with the start and end of its last two periods. A design may act
// on it for a while after it has ended
class timed_condition extends uvm_object;
  local bit is_true;
  local realtime since;
  local realtime past_since;
  local realtime past_until;
  local bit has_past;

  `uvm_object_utils(timed_condition)

  function new(string name = "");
    super.new(name);
  endfunction

  function void restart();
    is_true = 0;
    has_past = 0;
  endfunction

  function void set(bit value);
    if (value == is_true) return;
    is_true = value;
    if (value) since = $realtime;
    else begin
      has_past = 1;
      past_since = since;
      past_until = $realtime;
    end
  endfunction

  function bit holds();
    return is_true;
  endfunction

  // Condition holds now and has held since before that moment
  function bit began_before(realtime moment);
    return is_true && since < moment;
  endfunction

  // Condition held at any moment between the two given ones
  function bit held_between(realtime first, realtime last);
    return is_true && since <= last ||
           has_past && past_until >= first && past_since <= last;
  endfunction
endclass
