// Memory behind a device agent. It answers requests in order until the test
// ends.
class tl_mem_seq extends uvm_sequence #(tl_seq_item);
  localparam int OFFSET_W = $clog2(TL_MASK_W);

  local logic [TL_DATA_W-1:0] mem [logic [TL_ADDR_W-1:0]];

  `uvm_object_utils(tl_mem_seq)
  `uvm_declare_p_sequencer(tl_sequencer)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    tl_seq_item item;
    forever begin
      p_sequencer.request_fifo.get(item);
      access(item);
      start_item(item);
      finish_item(item);
    end
  endtask

  local function void access(tl_seq_item item);
    logic [TL_ADDR_W-1:0] word = item.address >> OFFSET_W;
    logic [TL_DATA_W-1:0] value = mem.exists(word) ? mem[word] : '0;
    if (item.is_write()) begin
      foreach (item.mask[i])
        if (item.mask[i]) value[i*8 +: 8] = item.data[i*8 +: 8];
      mem[word] = value;
    end
    item.rsp_data = item.is_write() ? '0 : value;
  endfunction
endclass
