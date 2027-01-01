// Software uses the mailbox with a remote that is fast, slow, or sometimes
// silent
class register_mailbox_test extends register_base_test;
  `uvm_component_utils(register_mailbox_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void configure();
    super.configure();
    cfg.vary_remote_registers();
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    return register_mailbox_sequence::type_id::create("stimulus");
  endfunction
endclass
