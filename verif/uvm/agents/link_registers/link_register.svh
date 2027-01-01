// One 32-bit register. Undefined bits are reserved and read as 0.
class link_register extends uvm_reg;
  localparam int unsigned WORD_BITS = 32;
  localparam int unsigned BYTE_BITS = 8;

  bit [WORD_BITS-1:0] judged;

  // Set if software may write any value while the link runs
  bit is_harmless;

  // Bits whose value after reset is set by the build
  bit [WORD_BITS-1:0] chosen_by_build;

  // Fields with a sticky attribute, which keep their value in a link reset
  bit [WORD_BITS-1:0] sticky;

  local bit [WORD_BITS-1:0] defined_bits;

  `uvm_object_utils(link_register)

  function new(string name = "");
    super.new(name, WORD_BITS, UVM_NO_COVERAGE);
  endfunction

  function void add(string name, int unsigned lsb, int unsigned size,
                    string access, bit [WORD_BITS-1:0] reset_value = 0,
                    register_owner_e owner = RegisterOwnerSoftware);
    uvm_reg_field field =
        uvm_reg_field::type_id::create(name, null, get_full_name());
    bit [WORD_BITS-1:0] mask = ((64'd1 << size) - 1) << lsb;
    field.configure(this, size, lsb, access, owner == RegisterOwnerHardware, reset_value,
                    1, 0, 0);
    case (owner)
      RegisterOwnerSoftware: judged |= mask;
      RegisterOwnerBuild:    chosen_by_build |= mask;
      default:               ;
    endcase
    if (owner != RegisterOwnerSoftware) field.set_compare(UVM_NO_CHECK);
    defined_bits |= mask;
  endfunction

  // uvm_reg_field applies the enable of its first byte to the whole field, so
  // the written bits are merged here. Some bits are cleared by writing 1, for
  // which a 0 has no effect.
  function void follow_write(bit [WORD_BITS-1:0] data,
                             bit [WORD_BITS-1:0] written);
    bit [WORD_BITS-1:0] merged = get_mirrored_value();
    uvm_reg_field fields[$];
    get_fields(fields);
    foreach (fields[i])
      if (fields[i].get_access() == "W1C")
        for (int unsigned j = 0; j < fields[i].get_n_bits(); j++)
          merged[fields[i].get_lsb_pos() + j] = 0;
    merged = merged & ~written | data & written;
    void'(predict(merged, '1, UVM_PREDICT_WRITE));
  endfunction

  // Like a domain reset, except for the sticky fields
  function void reset_link();
    bit [WORD_BITS-1:0] value = get_mirrored_value() & sticky |
                                get_reset() & ~sticky;
    void'(predict(value, '1, UVM_PREDICT_DIRECT));
  endfunction

  // Fields for which a write covers only some of their bytes
  function bit [WORD_BITS-1:0] partly_written(bit [BYTES-1:0] byte_enable);
    uvm_reg_field fields[$];
    get_fields(fields);
    foreach (fields[i]) begin
      int unsigned lsb = fields[i].get_lsb_pos();
      int unsigned size = fields[i].get_n_bits();
      int unsigned enabled = 0;
      for (int unsigned j = lsb; j < lsb + size; j++)
        enabled += byte_enable[j / BYTE_BITS];
      if (fields[i].get_access() == "RW" && enabled != 0 && enabled != size)
        for (int unsigned j = lsb; j < lsb + size; j++) partly_written[j] = 1;
    end
  endfunction

  // Called for the first read after a reset, before any write
  function void learn_choice(bit [WORD_BITS-1:0] data);
    uvm_reg_field fields[$];
    get_fields(fields);
    foreach (fields[i]) begin
      int unsigned lsb = fields[i].get_lsb_pos();
      uvm_reg_data_t mask = (64'd1 << fields[i].get_n_bits()) - 1;
      if (chosen_by_build[lsb]) fields[i].set_reset(data >> lsb & mask);
    end
  endfunction

  // Bits that software can change
  function bit [WORD_BITS-1:0] writable();
    uvm_reg_field fields[$];
    get_fields(fields);
    writable = 0;
    foreach (fields[i])
      if (fields[i].get_access() != "RO")
        writable |= ((64'd1 << fields[i].get_n_bits()) - 1) <<
                    fields[i].get_lsb_pos();
  endfunction

  function bit [WORD_BITS-1:0] cleared_by_one();
    uvm_reg_field fields[$];
    get_fields(fields);
    cleared_by_one = 0;
    foreach (fields[i])
      if (fields[i].get_access() == "W1C")
        cleared_by_one |= ((64'd1 << fields[i].get_n_bits()) - 1) <<
                          fields[i].get_lsb_pos();
  endfunction

  function bit is_read_only();
    uvm_reg_field fields[$];
    get_fields(fields);
    foreach (fields[i]) if (fields[i].get_access() != "RO") return 0;
    return 1;
  endfunction

  // Reserved bits read as 0, and writes to them are ignored
  function void add_reserved();
    int unsigned lsb = 0;
    while (lsb < WORD_BITS) begin
      int unsigned size = 0;
      while (lsb + size < WORD_BITS && !defined_bits[lsb + size]) size++;
      if (size != 0) add($sformatf("reserved_%0d", lsb), lsb, size, "RO");
      lsb += size + 1;
    end
  endfunction
endclass
