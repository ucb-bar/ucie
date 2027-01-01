// Makes the Upper Layer assert lp_linkerror
class layer_link_error_sequence extends layer_base_sequence;
  `uvm_object_utils(layer_link_error_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    raise_link_error();
  endtask
endclass
