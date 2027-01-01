// Measures the time of a wait. A Stall restarts the wait, but the design may
// have timed out in the clock before it sampled the Stall
class stallable_wait;
  local realtime starts[$];

  function new(realtime moment = $realtime);
    starts.push_back(moment);
  endfunction

  function void note_stall();
    starts.push_back($realtime);
  endfunction

  // Stall after that moment has no effect on the result
  function realtime elapsed(realtime moment = $realtime);
    int last = starts.size() - 1;
    while (last > 0 && starts[last] > moment) last--;
    return moment - starts[last];
  endfunction

  // For a wait whose end shows only some time later. A Stall before the timeout
  // restarts the wait. A Stall after the timeout doesn't, and the end of the
  // wait may show just after it
  function realtime waited_for(realtime timeout, realtime shown_within,
                               realtime moment = $realtime);
    int last = starts.size() - 1;
    while (last > 0 && starts[last] > moment) last--;
    if (last > 0 && moment - starts[last] <= shown_within &&
        starts[last] - starts[last-1] >= timeout) last--;
    return moment - starts[last];
  endfunction

  // For a wait that must have ended by then. A Stall after the limit can't
  // restart the wait, and neither can any later one
  function realtime longest_wait(realtime limit, realtime moment = $realtime);
    realtime start = starts[0];
    for (int i = 1; i < starts.size() && starts[i] <= moment; i++) begin
      if (starts[i] - start > limit) break;
      start = starts[i];
    end
    return moment - start;
  endfunction

  // For a wait that had ended at that moment. The design may have missed a
  // Stall just before it, and a later Stall has no effect
  function realtime given_up_after(realtime crossing_time,
                                   realtime moment = $realtime);
    given_up_after = moment - starts[0];
    foreach (starts[i])
      if (moment - starts[i] > crossing_time)
        given_up_after = moment - starts[i];
  endfunction
endclass
