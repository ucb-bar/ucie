// Supply of the remote. A power loss occurs between two strobes of a
// message, so that the design receives whole strobes and then none
class remote_power extends uvm_component;
  virtual sideband_power_if sideband_power_vif;

  localparam int unsigned WORD_BITS = 64;
  localparam realtime LOW_STROBE_TIME = 0.3ns;
  localparam int unsigned BETWEEN_PARTS_PERCENT = 10;

  // Maximum time for which a power loss waits for a message to interrupt
  localparam realtime LONGEST_WAIT = 500ns;

  // Position of the last power loss. After a complete header without its data,
  // the design can't distinguish the next word from that data
  bit is_between_parts;
  event lost;

  // Next power loss inside a message with data occurs after its header
  bit falls_between_parts;
  int unsigned bits_sent;

  local bit [WORD_BITS-1:0] word;
  local int unsigned bits_in_word;
  local bit awaits_data;

  `uvm_component_utils(remote_power)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual sideband_power_if)::get(this, "", "vif", sideband_power_vif))
      `uvm_fatal("missing_interface", "no sideband_power_if named vif")
  endfunction

  virtual task run_phase(uvm_phase phase);
    forever begin
      // Strobe falls once without a preceding high level when its driver
      // turns on
      @(posedge sideband_power_vif.strobe_in);
      @(negedge sideband_power_vif.strobe_in);
      word[bits_in_word] = sideband_power_vif.data_in;
      bits_in_word++;
      if (bits_in_word == WORD_BITS) finish_word();
    end
  endtask

  local function void finish_word();
    bits_in_word = 0;
    awaits_data = !awaits_data && word != CLOCK_PATTERN &&
                  carries_data(word[4:0]);
  endfunction

  function bit is_on();
    return sideband_power_vif.is_on;
  endfunction

  // Power loss occurs inside the next message or directly after it
  task cut_within(bit has_data);
    int unsigned bits = $urandom_range(has_data ? 2 * WORD_BITS : WORD_BITS, 1);
    if (has_data && (falls_between_parts || happens(BETWEEN_PARTS_PERCENT)))
      bits = WORD_BITS;
    falls_between_parts = 0;
    cut_after(bits, "message");
  endtask

  // Power loss occurs inside the next word of the pattern or after a
  // complete one
  task cut_within_pattern(bit is_first);
    if (!is_first) do begin
      @(negedge sideband_power_vif.strobe_in);
      #(LOW_STROBE_TIME);
    end while (word != CLOCK_PATTERN || bits_in_word != 0);
    cut_after($urandom_range(WORD_BITS - 1, 1), "pattern");
  endtask

  local task cut_after(int unsigned bits, string what);
    repeat (bits) @(negedge sideband_power_vif.strobe_in);
    #(LOW_STROBE_TIME);
    sideband_power_vif.is_on = 0;
    bits_sent = bits;
    is_between_parts = bits_in_word == 0 && awaits_data;
    `uvm_info("remote_power_lost", $sformatf("%0d bits into a %s%s", bits, what,
        is_between_parts ? ", between its header and its data" : ""), UVM_LOW)
    -> lost;
  endtask

  // At any time except inside a strobe. Half of the power losses wait for a
  // message and occur anywhere in its header, in its data, or between them
  task cut_now();
    if ($urandom_range(1)) wait_for_message();
    cut_at_once();
  endtask

  // Power loss occurs directly after the current strobe
  task cut_at_once();
    if (sideband_power_vif.strobe_in) @(negedge sideband_power_vif.strobe_in);
    #(LOW_STROBE_TIME);
    sideband_power_vif.is_on = 0;
    bits_sent = bits_in_word;
    is_between_parts = bits_in_word == 0 && awaits_data;
    `uvm_info("remote_power_lost", $sformatf("%0d bits into a %s", bits_sent,
        is_between_parts ? "message, between its header and its data" :
        awaits_data ? "message's data" : "word"), UVM_LOW)
    -> lost;
  endtask

  local task wait_for_message();
    bit is_in_data = $urandom_range(1);
    int unsigned bits = $urandom_range(WORD_BITS - 1, 1);
    if (is_in_data && $urandom_range(1)) bits = 0;
    fork
      begin
        fork
          wait (awaits_data == is_in_data && bits_in_word == bits);
          #(LONGEST_WAIT);
        join_any
        disable fork;
      end
    join
  endtask

  function void restore();
    sideband_power_vif.is_on = 1;
  endfunction
endclass
