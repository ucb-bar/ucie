typedef enum int {AwaitedResultPending, AwaitedResultMet, AwaitedResultOverdue,
                  AwaitedResultUndecided} awaited_result_e;

// One event that has to follow a cause
class awaited_event;
  local bit is_open;
  local bit was_late;
  local bit was_met;
  local realtime since;

  // Event is still due, and its time limit isn't over
  function bit is_undecided();
    return is_open && !was_late;
  endfunction

  // Late event is reported once until its cause ends. If the cause ends
  // before the time limit, the result is undecided.
  function awaited_result_e step(bit is_owed, bit has_come, realtime patience);
    if (!is_owed) begin
      step = AwaitedResultPending;
      if (is_open && has_come) step = AwaitedResultMet;
      else if (is_undecided()) step = AwaitedResultUndecided;
      is_open = 0;
      was_late = 0;
      was_met = 0;
      return step;
    end

    // Event that is already present counts as well, but only once for each
    // cause
    if (has_come) begin
      step = is_open || !was_met ? AwaitedResultMet : AwaitedResultPending;
      is_open = 0;
      was_met = 1;
      return step;
    end
    if (!is_open) begin
      is_open = 1;
      since = $realtime;
    end else if (!was_late && $realtime - since > patience) begin
      was_late = 1;
      return AwaitedResultOverdue;
    end
    return AwaitedResultPending;
  endfunction
endclass
