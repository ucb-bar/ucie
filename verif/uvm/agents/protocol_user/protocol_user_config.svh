// Settings of protocol_user_agent
class protocol_user_config extends uvm_object;
  uvm_active_passive_enum is_active = UVM_ACTIVE;
  bit has_coverage = 1;

  localparam int unsigned HOLDS_WORDS_PERCENT = 50;

  // Chance in percent, drawn once each time the link goes down, that the user
  // withdraws the waiting words
  int unsigned flush_percent = 0;

  // Chance in percent for each clock with the link up that the user withdraws a
  // waiting word, which isn't allowed
  int unsigned withdraw_percent = 0;

  // Clocks of the transmitter between two words
  random_delay gap_delay;

  `uvm_object_utils_begin(protocol_user_config)
    `uvm_field_enum(uvm_active_passive_enum, is_active, UVM_DEFAULT)
    `uvm_field_int(has_coverage, UVM_DEFAULT)
    `uvm_field_int(flush_percent, UVM_DEFAULT)
    `uvm_field_int(withdraw_percent, UVM_DEFAULT)
    `uvm_field_object(gap_delay, UVM_DEFAULT)
  `uvm_object_utils_end

  function new(string name = "");
    super.new(name);
    gap_delay = random_delay::type_id::create("gap_delay");
    gap_delay.set_range(0, 20);
  endfunction

  virtual function void vary_habits(bit may_be_slow = 1);
    gap_delay.vary(may_be_slow);
    flush_percent = happens(HOLDS_WORDS_PERCENT) ? 0 : $urandom_range(100, 1);
  endfunction
endclass
