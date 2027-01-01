// Predicts a status bit that hardware sets and software clears. For a short
// time after either event the bit may still show the old value
class logged_event extends uvm_object;
  realtime settling_time;

  // Counts the causes, so that a later check can detect a new one
  int unsigned causes;

  // Cause has occurred since software last cleared the bit
  local bit has_cause;
  local realtime last_cause;

  // 0 after an event that the spec leaves open
  local bit is_known;
  local realtime unknown_since;

  // Software read the bit as set after its last clear had settled, so a new
  // event has set it
  local bit is_seen;
  local realtime cleared_at;

  // Link reset by software holds the bit at 0
  local bit is_held;
  local realtime held_since;

  `uvm_object_utils(logged_event)

  function new(string name = "");
    super.new(name);
  endfunction

  function void restart();
    has_cause = 0;
    is_seen = 0;
    is_known = 1;
    is_held = 0;
  endfunction

  // Events until the release of the bit leave no trace
  function void hold_at_0();
    has_cause = 0;
    is_seen = 0;
    is_known = 1;
    is_held = 1;
    held_since = $realtime;
  endfunction

  // Read that began before the reset may still find the bit set
  function bit was_held_after(realtime since);
    return held_since >= since;
  endfunction

  // Event just before the release may show after it
  function void let_go(realtime race_time);
    is_held = 0;
    if (last_cause + race_time > $realtime) forget();
  endfunction

  function void forget();
    has_cause = 0;
    is_known = 0;
    unknown_since = $realtime;
  endfunction

  // Reset of the controller keeps the registers, but an event just before it
  // may be lost. Returns 1 if there was such an event
  function bit outlast_reset(realtime began, realtime race_time);
    if (!has_cause || last_cause + race_time <= began) return 0;
    forget();
    return 1;
  endfunction

  // Software has read a 0, so an event that was left open didn't count
  function void note_read_of_0(realtime since);
    if (!has_cause && unknown_since + settling_time < since) is_known = 1;
  endfunction

  function void note_read_of_1(realtime since);
    if (since > cleared_at + settling_time) is_seen = 1;
  endfunction

  function bit was_seen();
    return is_seen;
  endfunction

  // Event occurred at about the same time as the last clear
  function bit met_clear(realtime window);
    return last_cause != 0 && cleared_at != 0 &&
           last_cause <= cleared_at + window &&
           cleared_at <= last_cause + window;
  endfunction

  // Value that software read resolves what the spec leaves open
  function void settle(bit is_set);
    has_cause = is_set;
    is_known = 1;
  endfunction

  function void note_cause();
    causes++;
    has_cause = !is_held;
    last_cause = $realtime;
  endfunction

  function bit is_owed();
    return has_cause;
  endfunction

  function bit has_cause_since(realtime moment);
    return has_cause && last_cause >= moment;
  endfunction

  // Event that may count or not
  function void note_possible_cause();
    causes++;
    if (is_held) last_cause = $realtime;
    if (has_cause || is_held) return;
    is_known = 0;
    unknown_since = $realtime;
  endfunction

  // If a cause occurs at about the same time as the clear, it is unknown
  // whether the bit is still set
  function void clear(realtime since);
    is_known = !has_cause || last_cause + settling_time < since;
    unknown_since = $realtime;
    has_cause = 0;
    is_seen = 0;
    cleared_at = $realtime;
  endfunction

  function bit must_be_set(realtime since);
    return has_cause && last_cause + settling_time <= since;
  endfunction

  function bit must_be_clear();
    return is_known && !has_cause;
  endfunction
endclass
