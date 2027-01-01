// Starts a data clock during link training, at a random time after a reset. The
// clock may be stopped until then.
class clock_starter extends uvm_component;
  virtual clock_start_if clock_start_vif;
  random_delay delay;

  // PHY fault in which the clock stops in the middle of the training
  bit pauses;
  realtime pause;

  localparam int unsigned DELAY_MOST = 60;

  `uvm_component_utils(clock_starter)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    delay = random_delay::type_id::create("delay");
    delay.set_range(0, DELAY_MOST);
  endfunction

  virtual task run_phase(uvm_phase phase);
    forever begin
      wait (clock_start_vif.reset === 1);
      wait (clock_start_vif.reset === 0);
      #(delay.draw() * 1ns);
      clock_start_vif.is_training <= 1;
      if (pauses) begin
        #(pause);
        protocol_fault_pkg::moments++;
      end
      clock_start_vif.is_requested <= 1;
      wait (clock_start_vif.is_started && clock_start_vif.is_over || clock_start_vif.reset === 1);
      clock_start_vif.is_requested <= 0;
      clock_start_vif.is_training <= 0;
    end
  endtask
endclass
