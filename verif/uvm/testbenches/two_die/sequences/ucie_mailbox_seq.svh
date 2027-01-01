// Software that reads and writes registers of the far die through the mailbox.
// Each access is compared with the values that the far die's own software
// reads.
class ucie_mailbox_seq extends ucie_sw_seq;
  localparam string INDEX   = "mailbox_opcode";
  localparam string DATA    = "mailbox_data_lo";
  localparam string CONTROL = "mailbox_trigger";

  // Opcode bits that separate a write from a read, the configuration space from
  // memory, and 64 bits from 32
  localparam int WRITE_BIT  = 0;
  localparam int CONFIG_BIT = 2;
  localparam int WIDE_BIT   = 3;

  // Upper half of a word has a separate address for 32 bits
  localparam int HALF_BITS  = 32;
  localparam int HALF_LANES = 4;
  localparam int HALF_BYTES = 4;
  localparam int BYTE_BITS  = 8;

  // How software waits for the end of an access, by polling without a pause,
  // with pauses, or only once at the end of the time limit
  typedef enum int {MailboxPollAlways, MailboxPollSeldom, MailboxPollOnce} mailbox_poll_e;

  typedef enum logic [1:0] {
    MailboxStatusAborted = 2'b00,
    MailboxStatusUnsupported = 2'b01,
    MailboxStatusSuccess = 2'b11
  } mailbox_status_e;

  typedef struct {
    string       word;
    bit          config_space;
    logic [23:0] address;

    // Bits that a write may change without a side effect
    logic [63:0] writable;
  } target_t;

  // Far die's registers, read through its own port to compare
  ucie_reg_block far_regs;
  int unsigned   accesses = 20;
  mailbox_poll_e polling  = MailboxPollSeldom;

  // Time limit of one access, and the longest pause between two polls
  realtime     limit       = 20us;
  int unsigned max_rest_ns = 500;

  // Ends the sequence early
  bit            stop;

  // Access never ended, and the mailbox accepts no other one until it does
  bit            hangs;

  // For a link in training, whose settings a write could change
  bit            only_reads;

  // Only accesses that send data to the far die
  bit            only_writes;

  // Every access is one of 64 bits
  bit            only_wide;

  // Every access goes to this word
  string         only_word;

  // Far die may lose the access in a reset, so only its end is reported
  bit            may_be_lost;

  // Accesses that have started, the final status of the last one and its
  // duration
  int unsigned     started;
  mailbox_status_e ended_as;
  realtime         took;

  // Data of the last read, and the value that the far die's software read
  // before it
  uvm_reg_data_t got;
  uvm_reg_data_t expected;

  protected target_t targets [$];

  `uvm_object_utils(ucie_mailbox_seq)

  function new(string name = "");
    super.new(name);
    add("dvsec_id",                   1, 24'h00_0008, '0);
    add("link_status_changed_int_en", 1, 24'h00_0018, 64'h3f_0003);
    add("Vendor_Id",                  0, 24'h00_0000, '0);
    add("ts3_lane_mask_lo_m0",        0, 24'h00_1030, '1);
    add("handshake_timeout_cycles",   0, 24'h10_0080, '0);
  endfunction

  local function void add(
    string word, bit config_space, logic [23:0] address, logic [63:0] writable
  );
    target_t target_register;
    target_register.word         = word;
    target_register.config_space = config_space;
    target_register.address      = address;
    target_register.writable     = writable;
    targets.push_back(target_register);
  endfunction

  task body();
    if (only_writes) targets = targets.find(target_register) with (target_register.writable != 0);
    if (only_word != "") targets = targets.find(target_register)
        with (target_register.word == only_word);
    for (int i = 0; i < accesses && !stop && !hangs; i++)
      access(targets[$urandom_range(targets.size() - 1)],
             only_wide || $urandom_range(1));
  endtask

  // Lowest address bits are reserved, and so are the upper byte enables of
  // 32 bits. An odd access sets some of them and has to have the same effect.
  protected task access(
    target_t target, bit wide = $urandom_range(1), bit odd = 0
  );
    logic [4:0]  opcode  = '0;
    logic [63:0] data    = {$urandom, $urandom};
    bit          high    = !wide && $urandom_range(1);
    int          shift   = high ? HALF_BITS : 0;
    logic [7:0]  enables = $urandom_range(wide ? 'hff : 'hf);
    logic [63:0] reached = lanes(enables) << shift;
    logic [23:0] address = target.address + (high ? HALF_BYTES : 0);
    uvm_reg_data_t earlier, later, answer;
    mailbox_status_e       status;
    opcode[WRITE_BIT] = target.writable != 0 && !only_reads &&
                         (only_writes || $urandom_range(1));
    opcode[CONFIG_BIT] = target.config_space;
    opcode[WIDE_BIT]   = wide;
    if (odd) begin
      address += $urandom_range((wide ? 2 * HALF_BYTES : HALF_BYTES) - 1, 1);
      if (!wide) enables[7:HALF_LANES] = $urandom;
    end
    read_far(target.word, earlier);
    transfer(opcode, enables, address, data, answer, status);
    read_far(target.word, later);
    got      = answer;
    expected = earlier & reached;
    if (hangs || may_be_lost) return;
    if (status != MailboxStatusSuccess)
      `uvm_error("mailbox_access_succeeds", $sformatf(
        "expected opcode %b at 0x%0h to succeed, the status is %b", opcode,
        address, status))
    else if (opcode[WRITE_BIT])
      check(target, "after a write", later,
            merge(earlier, data << shift, reached & target.writable));
    else
      check(target, "in a read", (answer << shift) & reached,
            earlier & reached);
  endtask

  // One access through the mailbox
  task transfer(
    input  logic [4:0] opcode, logic [7:0] enables, logic [23:0] address,
           logic [63:0] data,
    output uvm_reg_data_t answer, mailbox_status_e status
  );
    uvm_reg_data_t control;
    realtime       start;
    bit            busy = 1;
    write_word(INDEX, 64'({address, enables, opcode}));
    write_word(DATA, data);

    // Same write clears the status of the last access
    write_word(CONTROL, regs.word(CONTROL).field_mask("mailbox_status") |
                        regs.word(CONTROL).field_mask(CONTROL));
    start = $realtime;
    started++;
    while (busy && $realtime - start < limit) begin
      case (polling)
        MailboxPollSeldom: #($urandom_range(max_rest_ns) * 1ns);
        MailboxPollOnce:   #(limit);
        default:     ;
      endcase
      read_word(CONTROL, control);
      busy = field_of(control, CONTROL, CONTROL);
    end
    hangs = busy;
    took  = $realtime - start;
    if (busy && !may_be_lost)
      `uvm_error("mailbox_stuck", $sformatf(
        "expected the trigger to clear within %0.0f us, opcode %b at 0x%0h hangs",
        limit / 1us, opcode, address))
    status = mailbox_status_e'(field_of(control, CONTROL, "mailbox_status"));
    ended_as = status;
    read_word(DATA, answer);
  endtask

  local function void check(
    target_t target, string when_seen, logic [63:0] got, logic [63:0] expected
  );
    if (got !== expected)
      `uvm_error("mailbox_data", $sformatf(
        "expected 0x%0h in the far %s %s, actual 0x%0h", expected, target.word,
        when_seen, got))
  endfunction

  local function logic [63:0] lanes(logic [7:0] enables);
    foreach (enables[i])
      lanes[i * BYTE_BITS +: BYTE_BITS] = {BYTE_BITS{enables[i]}};
  endfunction

  local function logic [63:0] merge(
    logic [63:0] previous_data, logic [63:0] data, logic [63:0] mask
  );
    return (previous_data & ~mask) | (data & mask);
  endfunction

  protected task read_far(string word, output uvm_reg_data_t value);
    uvm_status_e status;
    far_regs.word(word).read(status, value, UVM_FRONTDOOR, .parent(this));
    if (status != UVM_IS_OK)
      `uvm_error("sw_read_mailbox", $sformatf("read of %s was refused", word))
  endtask
endclass
