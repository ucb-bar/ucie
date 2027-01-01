// One state request and the state that it ended in. The monitor also uses it
// for each change of the request or of the state.
class fdi_item extends uvm_sequence_item;
  fdi_state_e request;
  fdi_state_e status;

  // States that end the wait for an answer
  fdi_state_e answers [$];
  realtime    limit = 20us;
  bit         answered;
  realtime    took;

  `uvm_object_utils(fdi_item)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual function string convert2string();
    return $sformatf("requests %s, state is %s", request.name(),
                     status.name());
  endfunction
endclass
