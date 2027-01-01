// Request or the answer for Active can't leave before the link retrains.
// Each side sends its request again after the Retrain, and may still have only
// one open
class adapter_queued_active_test extends adapter_queued_message_test;
  `uvm_component_utils(adapter_queued_active_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_queued_message_sequence stimulus;
    if (!$cast(stimulus, super.create_sequence()))
      `uvm_fatal("sequence", "not the sequence of the queued messages")
    stimulus.only_active_in_retrain = 1;
    return stimulus;
  endfunction
endclass
