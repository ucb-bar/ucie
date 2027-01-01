// Sends the words of the remote's Adapter in ACTIVE, distributed over the
// active Lanes
class remote_data_source extends uvm_component;
  remote_choices choices;
  remote_link_status status;
  remote_transmitter transmitter;
  sideband_adapter_partner adapter;
  remote_rdi_partner rdi;

  // In Raw Format both dies use words of the same size. A Retrain may occur
  // between two words but not within one
  localparam int unsigned WORD_BYTES = verif_cfg_pkg::N_BYTES;

  // Enough planned groups for a transfer without a gap
  localparam int unsigned GROUPS_AHEAD = 8;

  // Publishes every word when the Transmitter receives it
  uvm_analysis_port #(data_group) word_port;

  `uvm_component_utils(remote_data_source)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    word_port = new("word_port", this);
  endfunction

  // Returns once the last word is being transmitted, and continues after a
  // Retrain
  task send_words(int unsigned count);
    repeat (count) begin
      do begin
        wait_for_open_link();
        while (transmitter.count_planned() > GROUPS_AHEAD)
          #(transmitter.group_time());
      end while (rdi.is_leaving || !adapter.is_in_active());
      plan_word();
      repeat (choices.idle_groups.draw()) plan_idle();
    end
  endtask

  // Link may be lost while a request to leave Active is pending
  local task wait_for_open_link();
    do begin
      adapter.wait_for_active();
      wait (!rdi.is_leaving);
    end while (!adapter.is_in_active());
  endtask

  // Byte 0 uses the lowest active Lane, and each group takes the next bytes
  local function void plan_word();
    data_group word = data_group::type_id::create("word");
    int unsigned lanes[$];
    bit is_split = happens(choices.split_word_percent);
    repeat (WORD_BYTES) word.bytes.push_back(draw_byte());
    word_port.write(word);
    for (int unsigned lane = 0; lane < DATA_LANES; lane++)
      if (lanes_of(status.transmit_map) >> lane & 1) lanes.push_back(lane);
    for (int unsigned first = 0; first < WORD_BYTES; first += lanes.size())
    begin
      remote_transmitter::planned_group_s group;
      group.has_data = 1;
      foreach (lanes[i]) group.bytes[lanes[i]] = word.bytes[first+i];
      transmitter.plan_group(group);
      if (is_split) plan_idle();
    end
  endfunction

  local function bit [7:0] draw_byte();
    if (happens(choices.zero_byte_percent)) return '0;
    return 8'($urandom());
  endfunction

  local function void plan_idle();
    remote_transmitter::planned_group_s group;
    group.has_data = 0;
    transmitter.plan_group(group);
  endfunction
endclass
