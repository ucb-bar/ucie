// Bytes of one valid frame, in the order of the Adapter
class data_group extends uvm_sequence_item;
  byte unsigned bytes[$];

  // Valid was neither a frame nor idle
  bit           is_misframed;

  `uvm_object_utils(data_group)

  function new(string name = "");
    super.new(name);
  endfunction
endclass
