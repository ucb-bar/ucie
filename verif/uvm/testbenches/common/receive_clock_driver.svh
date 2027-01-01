// Runs and stops the PHY's receive clock for a design with a separate one. The
// clock may stop between two words, without any edge beyond those that the
// words need
class receive_clock_driver extends uvm_component;
  virtual clock_reset_if clock_reset_vif;

  // Number of clocks for which the clock runs without a word, and for which it
  // is stopped
  random_delay running;
  random_delay parked;

  // Clock stops as soon as possible and then only runs for a word
  bit runs_for_words_only;

  `uvm_component_utils(receive_clock_driver)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    running = random_delay::type_id::create("running");
    parked = random_delay::type_id::create("parked");
    running.set_range(0, 40);
    parked.set_range(1, 100);
    running.vary();
    parked.vary();
    runs_for_words_only = $urandom_range(1);
  endfunction

  virtual task run_phase(uvm_phase phase);
    `uvm_info("parks", $sformatf("runs up to %0d, stops up to %0d, %s 0b%0b",
                                 running.maximum, parked.maximum,
                                 "only for words", runs_for_words_only),
              UVM_LOW)
    forever begin
      let_run(0);
      wait (!runs_for_words_only);
      wait_clocks(parked.draw());
      let_run(1);
      wait_clocks(running.draw());
    end
  endtask

  protected virtual function void let_run(bit runs);
    clock_reset_vif.receive_clock_runs = runs;
  endfunction

  protected virtual task wait_clocks(int unsigned clocks);
    repeat (clocks) @(posedge clock_reset_vif.receive_clock_source);
  endtask
endclass
