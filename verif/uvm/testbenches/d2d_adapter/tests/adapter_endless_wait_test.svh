// Software has disabled the timeouts, so the Adapter waits for the remote until
// another event ends the link
class adapter_endless_wait_test extends adapter_timeout_test;
  `uvm_component_utils(adapter_endless_wait_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function int unsigned choose_timeout(
      int unsigned by_default);
    return 0;
  endfunction
endclass
