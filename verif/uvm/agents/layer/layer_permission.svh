// Limits a driver for conditions from outside its interface, such as a
// handshake with the remote. By default everything is permitted.
class layer_permission extends uvm_object;
  // For the Lower Layer. A trained link is not present before the handshake
  // with the remote, and the remote sends no data before its own side is ready.
  bit shows_presence = 1;
  bit sends_data = 1;

  // For the Lower Layer. With this bit set, a commanded change of state is
  // accepted in every state, even before the link is present.
  bit obeys_when_absent = 0;

  // For the Upper Layer, outside Active
  bit asks_for_active = 1;

  local bit is_closed[state_status_e];

  `uvm_object_utils(layer_permission)

  function new(string name = "");
    super.new(name);
  endfunction

  function void set_entry(state_status_e status, bit may_enter);
    is_closed[status] = !may_enter;
  endfunction

  function bit may_enter(logic [3:0] status);
    state_status_e known = state_status_e'(status);
    return !is_closed.exists(known) || !is_closed[known];
  endfunction
endclass
