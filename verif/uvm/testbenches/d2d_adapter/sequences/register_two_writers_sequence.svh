// Remote writes some bytes of the mailbox registers while software fills
// them for an access. Software then reads which of the two writes was last
class register_two_writers_sequence extends register_base_sequence;
  localparam int unsigned ROUNDS = 60;

  // About as long as software takes for its four writes
  localparam int unsigned APART_MOST = 24;
  localparam int unsigned LONG_PERCENT = 30;

  `uvm_object_utils(register_two_writers_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    settle();
    repeat (ROUNDS) begin
      fork
        begin
          wait_clocks($urandom_range(APART_MOST));
          write_from_remote();
        end
        use_mailbox(1, 1);
      join
      look_at(model.mailbox_index_low);
      look_at(model.mailbox_index_high);
    end
    settle();
  endtask

  local task write_from_remote();
    link_register registers[$] = '{
        model.mailbox_index_low, model.mailbox_index_high,
        model.mailbox_data_low, model.mailbox_data_high};
    link_register register = registers[$urandom_range(registers.size() - 1)];
    bit [BYTES-1:0] enables = $urandom_range(2 ** BYTES - 1, 1);
    write_over(p_sequencer.remote_sequencer, register, enables,
               !register.get_address()[2] && happens(LONG_PERCENT));
  endtask

  local task look_at(link_register register);
    word_t word;
    access(0, register.get_address(), word);
  endtask
endclass
