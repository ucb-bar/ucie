// One 64-bit word of the register port. Two 32-bit registers can share a word,
// so software can read a status and its control in one access.
class ucie_reg_word extends uvm_reg;
  local uvm_reg_field by_name [string];

  // Bits that are cleared by writing 1. A read-modify-write writes 0 to them
  local uvm_reg_data_t clear_on_one;

  // Bits that keep the value software writes
  local uvm_reg_data_t kept;

  `uvm_object_utils(ucie_reg_word)

  function new(string name = "");
    super.new(name, UCIE_WORD_BITS, UVM_NO_COVERAGE);
  endfunction

  function void add_table_field(reg_field_t field_row);
    uvm_reg_field field = uvm_reg_field::type_id::create(field_row.field);
    field.configure(this, field_row.width, field_row.lsb, field_row.access, field_row.is_volatile,
                    field_row.reset, field_row.has_reset, 0, 0);
    by_name[field_row.field] = field;
    if (field_row.access == "W1C") clear_on_one |= field_mask(field_row.field);
    if (field_row.access == "RW" && !field_row.is_volatile) kept |= field_mask(field_row.field);
  endfunction

  function uvm_reg_data_t kept_mask();
    return kept;
  endfunction

  function uvm_reg_data_t field_mask(string field);
    uvm_reg_data_t ones = '1;
    uvm_reg_field  f    = find_field(field);
    return (ones >> (UCIE_WORD_BITS - f.get_n_bits())) << f.get_lsb_pos();
  endfunction

  function uvm_reg_data_t extract(uvm_reg_data_t word, string field);
    return (word & field_mask(field)) >> find_field(field).get_lsb_pos();
  endfunction

  // Returns the word with one field changed and without clearing a status bit
  function uvm_reg_data_t insert(
    uvm_reg_data_t word, string field, uvm_reg_data_t value
  );
    uvm_reg_data_t mask = field_mask(field);
    return (word & ~clear_on_one & ~mask) |
           ((value << find_field(field).get_lsb_pos()) & mask);
  endfunction

  local function uvm_reg_field find_field(string field);
    if (!by_name.exists(field))
      `uvm_fatal("no_field", $sformatf("%s has no field %s", get_name(),
                                       field))
    return by_name[field];
  endfunction
endclass
