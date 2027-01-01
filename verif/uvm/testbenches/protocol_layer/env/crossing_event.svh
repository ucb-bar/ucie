// Events of one clock that are reported in another clock
class crossing_event;
  local int unsigned unreported;
  local bit waits;
  local realtime last_added;

  // Every event may have its own report
  function void add(bit is_owed);
    unreported++;
    last_added = $realtime;
    if (is_owed) waits = 1;
  endfunction

  // Returns whether an event is left for one more report. Events that shared a
  // report or had none expire after the report time. Otherwise they would hide
  // a report without a cause.
  function bit take_report(realtime report_time);
    if ($realtime - last_added > report_time) unreported = 0;
    if (unreported == 0) return 0;
    unreported--;
    return 1;
  endfunction

  function bit is_waiting();
    return waits;
  endfunction

  function void end_wait();
    waits = 0;
  endfunction
endclass
