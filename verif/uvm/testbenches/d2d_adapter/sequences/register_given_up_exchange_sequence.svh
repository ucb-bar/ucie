// The Protocol Layer requests LinkReset or Disabled while the link comes up, so
// that FDI leaves Reset before the two advertisements have crossed. Then the
// next link comes up, and software keeps reading the result of the exchange
class register_given_up_exchange_sequence extends register_base_sequence;
  localparam int unsigned ROUNDS = 20;
  localparam int unsigned ROUNDS_MOST = 100;
  localparam int unsigned READ_PAUSE_MOST = 12;

  // From the end of the last link, and from the start of this one
  localparam int unsigned EARLY_MOST = 200;
  localparam int unsigned LEAD_MOST = 10;

  // Set by the test, which needs the case at least once
  parameter_exchange_checker exchange;

  local bit is_over;

  `uvm_object_utils(register_given_up_exchange_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual task body();
    settle();
    for (int unsigned i = 0;
         i < ROUNDS || i < ROUNDS_MOST && exchange.exchanges_given_up == 0;
         i++) begin
      take_link_down();
      is_over = 0;
      fork
        begin
          give_up();
          settle();
          is_over = 1;
        end
        watch();
      join
    end
  endtask

  local task give_up();
    layer_link_status fdi = p_sequencer.fdi_sequencer.link;
    layer_link_status rdi = p_sequencer.rdi_sequencer.link;
    state_status_e reached;
    state_status_e given_up;
    fork
      request_state(RequestActive, reached);
      begin
        wait (fdi.status === StatusReset);
        if ($urandom_range(1)) wait_clocks($urandom_range(EARLY_MOST));
        else begin
          wait (rdi.status === StatusActive);
          wait_clocks($urandom_range(LEAD_MOST));
        end
        request_state($urandom_range(1) ? RequestDisabled : RequestLinkReset,
                      given_up);
      end
    join
  endtask

  local task watch();
    word_t word;
    while (!is_over) begin
      wait_clocks($urandom_range(READ_PAUSE_MOST));
      access(0, model.header_log_2.get_address(), word);
    end
  endtask
endclass
