// PHY retrains a new link just as the two advertisements cross, while
// software keeps reading the result of the exchange
class register_cut_exchange_sequence extends register_base_sequence;
  localparam int unsigned ROUNDS = 40;

  // From the new link to the request of the PHY to leave it, about as long as
  // the exchange takes
  localparam int unsigned LEAD_MOST = 12;
  localparam int unsigned QUICK_EXIT = 4;
  localparam int unsigned USUAL_EXIT = 40;
  localparam int unsigned READ_PAUSE_MOST = 12;

  local bit is_over;

  `uvm_object_utils(register_cut_exchange_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    settle();
    repeat (ROUNDS) begin
      take_link_down();
      is_over = 0;
      fork
        begin
          settle();
          is_over = 1;
        end
        cut_exchange();
        watch();
      join
    end
  endtask

  local task cut_exchange();
    layer_config phy = p_sequencer.rdi_sequencer.cfg;
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    phy.transition_delay.set_range(0, QUICK_EXIT);
    wait (rdi.status === StatusActive);
    wait_clocks($urandom_range(LEAD_MOST));
    if (rdi.status === StatusActive) command_phy(StatusRetrain);
    phy.transition_delay.set_range(0, USUAL_EXIT);
  endtask

  local task watch();
    word_t word;
    while (!is_over) begin
      wait_clocks($urandom_range(READ_PAUSE_MOST));
      access(0, model.header_log_2.get_address(), word);
    end
  endtask
endclass
