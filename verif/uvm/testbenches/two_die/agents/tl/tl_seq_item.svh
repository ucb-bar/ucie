// One request and its answer. Addresses are aligned to the size, as the
// protocol requires.
class tl_seq_item extends uvm_sequence_item;
  rand tl_a_opcode_e         opcode;
  rand logic [TL_ADDR_W-1:0] address;
  rand logic [TL_SIZE_W-1:0] size;
  rand logic [TL_MASK_W-1:0] mask;
  rand logic [TL_DATA_W-1:0] data;

  rand int unsigned          gap;

  logic [TL_SRC_W-1:0]  source;
  logic [TL_DATA_W-1:0] rsp_data;
  logic                 denied;
  logic                 corrupt;
  realtime              start_time;
  realtime              end_time;

  constraint c_aligned_c  { (address & ((1 << size) - 1)) == 0; }
  constraint c_mask_c {
    if (opcode == TlAOpcodePutPartial) (mask & ~lanes(size, address[2:0])) == 0;
    else mask == lanes(size, address[2:0]);
  }
  constraint c_no_gap_c   { soft gap == 0; }

  `uvm_object_utils(tl_seq_item)

  function new(string name = "");
    super.new(name);
  endfunction

  static function logic [TL_MASK_W-1:0] lanes(
    logic [TL_SIZE_W-1:0] size, logic [2:0] offset
  );
    return TL_MASK_W'((1 << (1 << size)) - 1) << offset;
  endfunction

  function bit is_write();
    return opcode != TlAOpcodeGet;
  endfunction

  function string convert2string();
    if (is_write())
      return $sformatf("%s addr %h mask %h data %h", opcode.name(), address,
                       mask, data);
    return $sformatf("%s addr %h mask %h read %h", opcode.name(), address,
                     mask, rsp_data);
  endfunction

  virtual function void do_copy(uvm_object rhs);
    tl_seq_item other;
    super.do_copy(rhs);
    if (!$cast(other, rhs)) `uvm_fatal("tl_item", "copy from another type")
    opcode     = other.opcode;
    address    = other.address;
    size       = other.size;
    mask       = other.mask;
    data       = other.data;
    gap        = other.gap;
    source     = other.source;
    rsp_data   = other.rsp_data;
    denied     = other.denied;
    corrupt    = other.corrupt;
    start_time = other.start_time;
    end_time   = other.end_time;
  endfunction
endclass
