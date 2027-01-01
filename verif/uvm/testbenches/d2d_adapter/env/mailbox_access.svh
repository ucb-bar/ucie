// One access to the registers of the remote through the mailbox
class mailbox_access extends uvm_sequence_item;
  rand sideband_opcode_e opcode;
  rand bit [7:0]         byte_enable;
  rand bit [23:0]        address;
  rand bit [63:0]        data;
  rand int unsigned      gap;

  rand mailbox_flaw_e flaw;
  local rand bit [4:0] reserved_opcode;

  // Valid once the access has ended
  mailbox_result_s result;
  realtime ended_at;

  // First clock with the result, which may be accepted later
  realtime shown_at;

  // Result disappeared before it was accepted
  bit was_taken_back;

  // Time at which software set the trigger, or the pins first showed the
  // request
  realtime offered_at;

  // Last time at which software or the pins showed the access as open
  realtime last_seen_open;

  // For an access through the registers, the data that software read since the
  // trigger. A read half is completed with the other half of the access itself.
  // At the pins there is nothing to read before the end
  bit is_at_registers;
  bit [63:0] data_seen[$];
  bit data_was_written;

  // Writes of the remote or the Protocol Layer to the data since the trigger,
  // and the start of software's last read of each half
  mailbox_data_write_s later_writes[$];
  realtime             read_at[2];

  // Other values that the registers may hold after two writes at the same time
  mailbox_access other_orders[$];

  // Clocks to the timeout if software reset the link before the request left
  int signed clocks_left;

  localparam int unsigned GAP_MOST = 50;
  localparam bit [3:0] LAST_MEMORY_BLOCK = 4'h3;
  localparam bit [3:0] SHADOWED_REGISTERS = 4'hF;

  constraint a_register_opcode_c {
    opcode inside {SidebandOpcodeMemoryRead32, SidebandOpcodeMemoryWrite32,
                   SidebandOpcodeConfigurationRead32,
                   SidebandOpcodeConfigurationWrite32, SidebandOpcodeMemoryRead64,
                   SidebandOpcodeMemoryWrite64,
                   SidebandOpcodeConfigurationRead64, SidebandOpcodeConfigurationWrite64};
  }

  constraint mostly_without_flaw_c {
    flaw dist {MailboxFlawNone := 85, MailboxFlawReservedOpcode := 5,
               MailboxFlawUnalignedAddress := 5, MailboxFlawUpperBytes := 5,
               MailboxFlawReservedAddress := 5};
  }

  constraint a_reserved_opcode_c {
    !(reserved_opcode inside {
        SidebandOpcodeMemoryRead32, SidebandOpcodeMemoryWrite32, SidebandOpcodeConfigurationRead32,
        SidebandOpcodeConfigurationWrite32, SidebandOpcodeMemoryRead64, SidebandOpcodeMemoryWrite64,
        SidebandOpcodeConfigurationRead64, SidebandOpcodeConfigurationWrite64});
  }

  // Software aligns the address and enables the bytes that exist
  constraint fields_fit_opcode_c {
    solve opcode before address, byte_enable, flaw;
    if (flaw == MailboxFlawUnalignedAddress) {
      address[1:0] != 0 || is_64_bit_request(opcode) && address[2];
    } else {
      address[1:0] == 0;
      is_64_bit_request(opcode) -> address[2] == 0;
    }
    if (flaw == MailboxFlawUpperBytes) {
      !is_64_bit_request(opcode);
      byte_enable[7:4] != 0;
    } else {
      !is_64_bit_request(opcode) -> byte_enable[7:4] == 0;
    }
  }

  // Mostly a block that the spec defines
  constraint a_known_block_c {
    flaw == MailboxFlawReservedAddress -> is_configuration_access(opcode);
    if (is_configuration_access(opcode)) {
      (address[19:12] != 0) == (flaw == MailboxFlawReservedAddress);
      address[23:20] dist {0 := 20, SHADOWED_REGISTERS := 1, [1:14] :/ 1};
    } else {
      address[23:20] dist {[0:LAST_MEMORY_BLOCK] :/ 20,
                           SHADOWED_REGISTERS := 1, [4:14] :/ 1};
    }
  }

  constraint gaps_mostly_none_c { gap dist {0 := 1, [1:GAP_MOST] :/ 1}; }

  `uvm_object_utils(mailbox_access)

  function new(string name = "");
    super.new(name);
  endfunction

  function void post_randomize();
    if (flaw == MailboxFlawReservedOpcode)
      opcode = sideband_opcode_e'(reserved_opcode);
  endfunction

  // Derived from the fields, as a monitor has no other information
  function mailbox_flaw_e find_flaw();
    if (!is_register_request(opcode) || is_dms_request(opcode))
      return MailboxFlawReservedOpcode;
    if (address[1:0] != 0 || is_64_bit_request(opcode) && address[2])
      return MailboxFlawUnalignedAddress;
    if (!is_64_bit_request(opcode) && byte_enable[7:4] != 0)
      return MailboxFlawUpperBytes;
    if (is_configuration_access(opcode) && address[19:12] != 0)
      return MailboxFlawReservedAddress;
    return MailboxFlawNone;
  endfunction

  // Adapter has to refuse such a request without sending it
  function bit is_malformed();
    return find_flaw() == MailboxFlawReservedOpcode;
  endfunction

  // Address in the request, with the reserved bits at zero
  function bit [23:0] address_sent();
    address_sent = address;
    address_sent[1:0] = 0;
    if (is_64_bit_request(opcode)) address_sent[2] = 0;
    if (is_configuration_access(opcode)) address_sent[19:12] = 0;
  endfunction

  function bit [7:0] byte_enable_sent();
    return is_64_bit_request(opcode) ? byte_enable : byte_enable[3:0];
  endfunction

  // Adapter may refuse such a request without sending it
  function bit is_refusable();
    return is_malformed() || !is_for_known_block();
  endfunction

  function bit is_for_known_block();
    return address[23:20] <=
           (is_configuration_access(opcode) ? 0 : LAST_MEMORY_BLOCK);
  endfunction

  function mailbox_request_s pack_request();
    return '{opcode: opcode, byte_enable: byte_enable, address: address,
             data: data};
  endfunction

  function void unpack_request(mailbox_request_s request);
    opcode = sideband_opcode_e'(request.opcode);
    byte_enable = request.byte_enable;
    address = request.address;
    data = request.data;
  endfunction

  virtual function void do_copy(uvm_object rhs);
    mailbox_access other;
    super.do_copy(rhs);
    if (!$cast(other, rhs)) `uvm_fatal("copy", "not a mailbox access")
    unpack_request(other.pack_request());
    gap = other.gap;
    result = other.result;
    ended_at = other.ended_at;
    shown_at = other.shown_at;
    was_taken_back = other.was_taken_back;
    offered_at = other.offered_at;
    last_seen_open = other.last_seen_open;
    is_at_registers = other.is_at_registers;
    data_seen = other.data_seen;
    data_was_written = other.data_was_written;
    later_writes = other.later_writes;
    read_at = other.read_at;
    other_orders = other.other_orders;
    clocks_left = other.clocks_left;
  endfunction

  virtual function string convert2string();
    return $sformatf("%s 0b%0b address 0x%0h be 0x%0h data 0x%0h", opcode.name(),
                     opcode, address, byte_enable, data);
  endfunction

  function string result_text();
    mailbox_status_e status = mailbox_status_e'(result.status);
    return $sformatf("%s data 0x%0h header 0b%0b 0x%0h", status.name(),
                     result.data, result.has_header, result.header);
  endfunction
endclass
