// Link goes down while software waits for the mailbox, often with no
// timeout that could end it
class register_mailbox_exit_test extends register_base_test;
  `uvm_component_utils(register_mailbox_exit_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function int unsigned choose_timeout(
      int unsigned by_default);
    return $urandom_range(1) ? 0 : super.choose_timeout(by_default);
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    return register_mailbox_exit_sequence::type_id::create("stimulus");
  endfunction
endclass
