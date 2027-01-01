typedef enum bit {LayerDirectionDownward, LayerDirectionUpward} layer_direction_e;

// One Flit as transferred on the interface. Downward is from the Upper Layer.
class layer_flit extends uvm_sequence_item;
  layer_direction_e direction;
  byte unsigned     data[];

  // State during the transfer. FDI may carry data up before Active, and
  // data with a separate clock may still arrive in LinkError.
  logic [3:0]       status;

  // Flit arrived with pl_error, so the Upper Layer drops it
  bit               has_error;

  // pl_error was asserted without valid data
  bit               is_error_alone;

  `uvm_object_utils(layer_flit)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual function bit do_compare(uvm_object rhs, uvm_comparer comparer);
    layer_flit other;
    if (!$cast(other, rhs)) return 0;
    return super.do_compare(rhs, comparer) && data == other.data;
  endfunction

  virtual function string convert2string();
    if (is_error_alone) return {direction.name(), " pl_error with no word"};
    return $sformatf("%s %0d bytes starting 0x%02h 0x%02h", direction.name(),
                     data.size(), data[0], data[1]);
  endfunction
endclass
