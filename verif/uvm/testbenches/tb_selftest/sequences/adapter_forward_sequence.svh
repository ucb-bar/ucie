// Forwards words from one interface to the other, in the order of their arrival
class adapter_forward_sequence extends layer_base_sequence;
  mailbox #(layer_flit) words;

  `uvm_object_utils(adapter_forward_sequence)

  function new(string name = "");
    super.new(name);
    words = new();
  endfunction

  function void drop();
    layer_flit word;
    while (words.try_get(word));
  endfunction

  virtual task body();
    layer_flit word;
    forever begin
      layer_seq_item item = make_item(LayerOperationSendData);
      words.get(word);
      if (!word.is_error_alone) item.data = word.data;
      item.has_error = word.has_error;
      item.is_error_alone = word.is_error_alone;
      give(item);
    end
  endtask
endclass
