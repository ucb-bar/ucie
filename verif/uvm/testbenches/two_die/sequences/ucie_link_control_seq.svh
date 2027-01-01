// Software writes the link's control registers before any training. A width
// that the part doesn't support changes nothing, and a write of some bytes
// leaves the others unchanged, even if a field extends over two of them.
class ucie_link_control_seq extends ucie_sw_seq;
  localparam string CAPABILITY = "dvsec_id";
  localparam string CONTROL    = "raw_format_enable";

  // Code wider than the build, and a code that no width has
  localparam int WIDTHS  [] = '{1, 5};
  localparam int TARGETS [] = '{1, 2};

  // Upper bits of the target speed are in the second byte. The lower ones
  // share the first byte with the target width
  localparam logic [TL_MASK_W-1:0] FIRST_BYTE  = 1;
  localparam logic [TL_MASK_W-1:0] SECOND_BYTE = 2;
  localparam int                   UPPER_SPEED = 4;

  `uvm_object_utils(ucie_link_control_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    uvm_reg_data_t control;
    read_word(CONTROL, control);
    foreach (WIDTHS[i]) refuse_width(WIDTHS[i]);
    write_bytes(control, 0, $urandom_range(3, 1), FIRST_BYTE);
    write_bytes(control, UPPER_SPEED, $urandom_range(3), FIRST_BYTE);
    write_bytes(control, 0, UPPER_SPEED | $urandom_range(3), SECOND_BYTE);
    write_bytes(control, UPPER_SPEED, $urandom_range(3), SECOND_BYTE);
    write_bytes(control, UPPER_SPEED, $urandom_range(3),
                FIRST_BYTE | SECOND_BYTE);
    write_word(CONTROL, control);
  endtask

  // Target width also has to stay unchanged. It reads as the maximum until
  // software writes it
  local task refuse_width(int code);
    uvm_reg_data_t capable, control, now_capable, now_control;
    read_word(CAPABILITY, capable);
    read_word(CONTROL, control);
    write_field(CAPABILITY, "max_link_width", code);
    read_word(CAPABILITY, now_capable);
    read_word(CONTROL, now_control);
    if (now_capable != capable || now_control != control)
      `uvm_error("max_width_kept", $sformatf(
        {"expected 0x%0h and 0x%0h of %s to stay after a write of %0d to its ",
         "maximum link width, actual 0x%0h and 0x%0h"}, capable, control,
        log.get_name(), code, now_capable, now_control))
  endtask

  // Disabled bytes intentionally have different data
  local task write_bytes(
    uvm_reg_data_t control, int old_speed, int new_speed,
    logic [TL_MASK_W-1:0] mask
  );
    tl_seq_item       item = tl_seq_item::type_id::create("item");
    uvm_sequence_item answer;
    uvm_reg_data_t    before_it, expected, got, bits;
    int               turn = $urandom_range(1);
    before_it = settings(control, old_speed, TARGETS[turn]);
    write_word(CONTROL, before_it);
    item.opcode  = TlAOpcodePutPartial;
    item.address = regs.word(CONTROL).get_address();
    item.size    = TL_WORD_SIZE;
    item.mask    = mask;
    item.data    = settings(control, new_speed, TARGETS[1 - turn]);
    item.gap     = 0;
    foreach (item.mask[i]) bits[8 * i +: 8] = {8{item.mask[i]}};
    expected = (item.data & bits) | (before_it & ~bits);
    start_item(item);
    finish_item(item);

    // If the answer stayed in the queue, the next access would take it as its
    // own
    get_response(answer, item.get_transaction_id());
    read_word(CONTROL, got);
    if (got != expected)
      `uvm_error("bytes_written", $sformatf(
        {"expected link control 0x%0h of %s after a write of 0x%0h with the bytes ",
         "%b over 0x%0h, actual 0x%0h"}, expected, log.get_name(), item.data, mask,
        before_it, got))
  endtask

  local function uvm_reg_data_t settings(
    uvm_reg_data_t control, int speed, int width
  );
    uvm_reg_data_t whole;
    whole = regs.word(CONTROL).insert(control, "target_link_speed", speed);
    return regs.word(CONTROL).insert(whole, "target_link_width", width);
  endfunction
endclass
