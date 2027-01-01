// Reads and writes every built register once from the remote and once from the
// Protocol Layer
class register_both_ways_sequence extends register_base_sequence;
  `uvm_object_utils(register_both_ways_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    settle();
    use_all(p_sequencer.remote_sequencer);
    use_all(p_sequencer.software_sequencer);
    settle();
  endtask

  local task use_all(sideband_sequencer side);
    bit [ADDRESS_BITS-1:0] addresses[$];
    vendor_register_map::find_built(model, addresses);
    addresses.shuffle();
    foreach (addresses[i]) begin
      read_over(side, addresses[i]);
      write_over_side(side, addresses[i]);
    end
  endtask

  local task read_over(sideband_sequencer side,
                       bit [ADDRESS_BITS-1:0] address);
    register_read_sequence reads =
        register_read_sequence::type_id::create("reads");
    reads.model = model;
    reads.addresses = '{address};
    reads.start(side, this);
  endtask

  // Register with side effects is written with its own value, without the
  // bits that a 1 clears
  local task write_over_side(sideband_sequencer side,
                             bit [ADDRESS_BITS-1:0] address);
    link_register register = model.find(address);
    byte_write_sequence item = byte_write_sequence::type_id::create("item");
    if (!item.randomize()) `uvm_fatal("randomize", "write of a register")
    item.model = model;
    item.address = address;
    item.enables = '1;
    item.has_data = register == null || !register.is_harmless;
    if (item.has_data) access(0, address, item.data);
    if (register != null) item.data &= ~register.cleared_by_one();
    item.start(side, this);
  endtask
endclass
