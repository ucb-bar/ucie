// Settings of one link agent
class link_agent_cfg extends uvm_object;
  virtual link_if link_vif;

  // Name of the sending die, for messages
  string          from = "die";

  // Reset can cut a packet during its transfer. The next packet then
  // completes it on the wires, however much later it arrives. A packet is
  // therefore judged by whether it began before the end of the reset.
  int unsigned broken_packets;

  // Packets with a wrong bit injected by a test that haven't arrived yet
  int unsigned   wrong_by_test;
  local bit      cut_open;
  local realtime cut_end;

  `uvm_object_utils(link_agent_cfg)

  function new(string name = "");
    super.new(name);
  endfunction

  function void start_cut();
    cut_open = 1;
  endfunction

  function void end_cut();
    cut_open = 0;
    cut_end  = $realtime;
    link_vif.sb_cuts++;
  endfunction

  function bit is_cut();
    return cut_open;
  endfunction

  function bit was_cut(realtime packet_start);
    return cut_open || packet_start < cut_end;
  endfunction
endclass
