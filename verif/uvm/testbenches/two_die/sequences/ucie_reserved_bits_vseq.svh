// Sets random reserved bits of the messages on the wires, as a remote of a
// later version may. They have no meaning yet, so the link has to behave as
// without them. The bits before the message code change in one die's messages
// and those after it in the other's, and then the dies swap.
class ucie_reserved_bits_vseq extends ucie_link_vseq;
  typedef enum int {ReservedBitsTargetAllMessages,
      ReservedBitsTargetRdiRequests} reserved_bits_target_e;

  // Shorter than the gap between two packets
  localparam realtime LOOK_TIME  = 10ns;
  localparam int      SOME_WORDS = 64;

  // Reserved bits of every message, and those after its code
  localparam bit [63:0] HEADER_BITS = 64'h3800_0000_1fc0_3fe0;
  localparam bit [63:0] LATER_BITS  = 64'h3800_0000_1fc0_0000;

  // All of MsgInfo is reserved in a request to the remote's RDI
  localparam bit [63:0] INFO_BITS   = 64'h00ff_ff00_0000_0000;
  localparam bit [7:0]  RDI_REQUEST = 8'h01;

  // Separates a message, with data or without, from all other packets
  localparam bit [4:0] MESSAGE    = 5'b10010;
  localparam bit [4:0] IS_MESSAGE = 5'b10110;

  local reserved_bits_target_e     targets [NUM_DIES] = '{ReservedBitsTargetAllMessages,
      ReservedBitsTargetRdiRequests};
  local int unsigned changed [reserved_bits_target_e];

  // Last link was checked, so the changes stop
  local bit          is_over;

  `uvm_object_utils(ucie_reserved_bits_vseq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    int die = $urandom_range(NUM_DIES - 1);
    num_words = SOME_WORDS;
    if ($urandom_range(1)) swap();
    fork
      start_memories();
      change_messages(0);
      change_messages(1);
    join_none
    bring_up_and_check();
    repeat (NUM_DIES) begin
      check_link("a training");
      if (!links_up()) return;
      fork
        serve_retrain(0, ucie_retrain_seq::type_id::create("redo"), 1);
        serve_retrain(1, ucie_retrain_seq::type_id::create("redo"), 0);
      join
      check_link("a retrain");
      if (!links_up()) return;
      reset_link(die);

      // Change may not stop halfway through a packet
      #(DOWN_REST);
      swap();
      restart_link(die);
    end
    check_link("the last training");

    // Edit that waits for a message would still be active when the run ends.
    // A link that is up sends none without a request, so this cuts no packet in
    // half.
    is_over = 1;
    foreach (targets[i]) wait_for_no_edit(cfg.link_cfg[i].link_vif);
    foreach (changed[i])
      `uvm_info("reserved_bits_changed", $sformatf("%0d changes in %s", changed[i],
                                      i.name()), UVM_LOW)
    if (changed.num() != NUM_DIES)
      `uvm_error("reserved_case",
        "expected both kinds of messages to change")
  endtask

  local function void swap();
    foreach (targets[i])
      targets[i] = targets[i] == ReservedBitsTargetAllMessages ?
          ReservedBitsTargetRdiRequests : ReservedBitsTargetAllMessages;
  endfunction

  local task check_link(string description);
    if (links_up()) send_traffic();
    else `uvm_error("reserved_no_link", $sformatf(
      "expected a link after %s with reserved bits set, actual %s and %s", description,
      cfg.log[0].state().name(), cfg.log[1].state().name()))
  endtask

  local task change_messages(int die);
    virtual link_if link_vif = cfg.link_cfg[die].link_vif;
    while (!is_over) begin
      reserved_bits_target_e target = targets[die];
      link_vif.edit_packet(new_edit(target));
      while (link_vif.sb_edits_asked != link_vif.sb_edits_made &&
             target == targets[die] && !is_over) #(LOOK_TIME);
      if (link_vif.sb_edits_asked == link_vif.sb_edits_made) changed[target]++;
      else link_vif.drop_edit();
    end
  endtask

  local task wait_for_no_edit(virtual link_if link_vif);
    while (link_vif.sb_edits_asked != link_vif.sb_edits_made) #(LOOK_TIME);
  endtask

  local function sb_edit_t new_edit(reserved_bits_target_e target);
    bit [63:0] bits = {$urandom, $urandom};
    new_edit       = '0;
    new_edit.match = MESSAGE;
    new_edit.care  = IS_MESSAGE;
    new_edit.flip  = bits & HEADER_BITS;
    if (target == ReservedBitsTargetRdiRequests) begin
      new_edit.match = sb_packet::OP_MSG;
      new_edit.care  = 5'h1f;
      new_edit.match[sb_packet::CODE_BIT +: 8] = RDI_REQUEST;
      new_edit.care[sb_packet::CODE_BIT +: 8]  = '1;
      new_edit.flip = bits & (LATER_BITS | INFO_BITS);
    end
    new_edit.flip[sb_packet::CP_BIT] = ^new_edit.flip;
  endfunction
endclass
