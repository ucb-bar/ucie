// Adds up the time of a state over any number of interruptions
class state_timer;
  local realtime counted;
  local realtime running_since;
  local bit is_running;

  // Time that the last restart discarded, and the time of that restart
  local realtime counted_before;
  local realtime restarted_at;

  function void set_running(bit should_run);
    if (should_run == is_running) return;
    if (is_running) counted += $realtime - running_since;
    running_since = $realtime;
    is_running = should_run;
  endfunction

  function bit is_on();
    return is_running;
  endfunction

  function void restart();
    counted_before = elapsed();
    restarted_at = $realtime;
    counted = 0;
    running_since = $realtime;
  endfunction

  // Design may have timed out in the clock before it sampled the event that
  // restarts the timer
  function realtime given_up_after(realtime crossing_time);
    realtime age = $realtime - restarted_at;
    return age <= crossing_time ? counted_before + age : elapsed();
  endfunction

  function realtime elapsed(realtime moment = $realtime);
    if (!is_running || moment < running_since) return counted;
    return counted + moment - running_since;
  endfunction
endclass
