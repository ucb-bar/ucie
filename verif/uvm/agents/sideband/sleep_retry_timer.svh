// "Permitted to retry PM entry handshake at least 2us after receiving" a PMNAK
// "OR if it received a corresponding PM Request". This class covers the
// requests of one die.
class sleep_retry_timer extends uvm_object;
  local bit refusal_seen;
  local realtime refusal_time;

  // The PM requests of the remote since the last local request
  local bit remote_request_seen[sideband_msg_e];

  `uvm_object_utils(sleep_retry_timer)

  function new(string name = "");
    super.new(name);
  endfunction

  // New link has no refused request to repeat
  function void forget();
    refusal_seen = 0;
    remote_request_seen.delete();
  endfunction

  function void note_refusal();
    refusal_seen = 1;
    refusal_time = $realtime;
  endfunction

  function void note_request_of_remote(sideband_msg_e message);
    remote_request_seen[message] = 1;
  endfunction

  function bit is_retry(sideband_msg_e message);
    return refusal_seen && !remote_request_seen.exists(message);
  endfunction

  function realtime waited(realtime time_of_request);
    return time_of_request - refusal_time;
  endfunction

  function void note_own_request();
    refusal_seen = 0;
    remote_request_seen.delete();
  endfunction
endclass
