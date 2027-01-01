// Link goes down while an access of the mailbox is open, often with no
// timeout that could end it
class adapter_mailbox_exit_test extends adapter_base_test;
  `uvm_component_utils(adapter_mailbox_exit_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function int unsigned choose_timeout(
      int unsigned by_default);
    return $urandom_range(1) ? 0 : super.choose_timeout(by_default);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_mailbox_exit_sequence stimulus =
        adapter_mailbox_exit_sequence::type_id::create("stimulus");
    stimulus.timeout_cycles = timeout_cycles;
    return stimulus;
  endfunction
endclass
