// The Adapter reports a protocol and a format that this layer never offered,
// and the block has to store them. With the offered ones the stored value would
// equal the reset value.
class protocol_other_format_test extends protocol_robustness_test;
  `uvm_component_utils(protocol_other_format_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void configure();
    super.configure();
    uvm_config_db #(bit)::set(this, "*", "names_any_protocol", 1);
  endfunction

  protected virtual function protocol_base_sequence create_sequence();
    return protocol_other_format_sequence::type_id::create("stimulus");
  endfunction
endclass
