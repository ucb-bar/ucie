// Uses the mailbox with a remote that is fast, slow, or sometimes silent
class adapter_mailbox_test extends adapter_base_test;
  `uvm_component_utils(adapter_mailbox_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void configure();
    super.configure();
    cfg.vary_remote_registers();
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    return adapter_mailbox_sequence::type_id::create("stimulus");
  endfunction
endclass
