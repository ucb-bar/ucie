// All registers of one die, accessed by their names in the design
class ucie_reg_block extends uvm_reg_block;
  local ucie_reg_word by_name [string];
  local ucie_reg_word by_offset [uvm_reg_addr_t];

  `uvm_object_utils(ucie_reg_block)

  function new(string name = "");
    super.new(name, UVM_NO_COVERAGE);
  endfunction

  virtual function void build();
    ucie_reg_word word;
    default_map = create_map("map", UCIE_REG_BASE, UCIE_WORD_BYTES,
                             UVM_LITTLE_ENDIAN);
    foreach (REG_FIELDS[i]) begin
      if (!by_name.exists(REG_FIELDS[i].word)) begin
        word = ucie_reg_word::type_id::create(REG_FIELDS[i].word);
        word.configure(this);
        by_name[REG_FIELDS[i].word]     = word;
        by_offset[REG_FIELDS[i].offset] = word;
        default_map.add_reg(word, REG_FIELDS[i].offset, "RW");
      end
      by_name[REG_FIELDS[i].word].add_table_field(REG_FIELDS[i]);
    end
  endfunction

  // Returns whether a register exists at this offset of a 64-bit word
  function bit has_word(uvm_reg_addr_t offset);
    return by_offset.exists(offset);
  endfunction

  function ucie_reg_word word(string name);
    if (!by_name.exists(name))
      `uvm_fatal("no_reg", $sformatf("no register called %s", name))
    return by_name[name];
  endfunction
endclass
