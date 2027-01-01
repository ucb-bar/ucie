// Remote writes a register of the design in SBINIT, and the data of that
// write has the bits of {SBINIT done req} or {SBINIT done resp}. The remote
// delays its own request and response after the write, so the design can't
// complete SBINIT in that time. The design currently accepts the data as the
// message, which is part of a known deviation and counted there. A reserved bit
// doesn't change the message, and the design accepts each source that the Link
// has. With another wrong bit or a reserved source the design must not accept
// the data, and nothing is excused
class early_done_data_test extends link_up_test;
  localparam int unsigned SHORT_TIMEOUT = 24000;
  localparam realtime PAUSE = 4us;

  // Remote samples the pause for its response when the first pause ends
  localparam realtime TIME_TO_READ = 100ns;
  localparam logic [3:0] LINK_IN_MBINIT = 2;
  localparam int unsigned CONTROL_PARITY_BIT = 62;

  typedef enum int {
    DoneDataExact, DoneDataReservedBitSet, DoneDataOtherSource, DoneDataWrongBit,
    DoneDataReservedSource
  } done_data_kind_e;

  // Only for injected faults
  static bit [63:0] wrong_bits;
  static done_data_kind_e wrong_kind;

  `uvm_component_utils(early_done_data_test)

  covergroup writes with function sample(bit is_answer, bit is_after_request,
                                         done_data_kind_e kind);
    option.per_instance = 1;
    option.comment = "a write in SBINIT with data that looks like its end";
    data: coverpoint is_answer;
    place: coverpoint is_after_request;
    kinds: coverpoint kind;
    each_place: cross data, place;
    each_kind: cross data, kinds;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    writes = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.state_timeout = SHORT_TIMEOUT;
    cfg.may_fail_trainings = 1;
    cfg.remote.starts_training = 0;
    cfg.post_randomize();
  endfunction

  virtual task run_stimulus();
    done_data_kind_e kind = kind.first();
    super.run_stimulus();
    do begin
      // After the remote's own request the design has already completed that
      // part
      write_early(.is_answer(0), .is_after_request(0), .kind(kind));

      // After it the design would enter MBINIT immediately if it accepted an
      // invalid one
      write_early(.is_answer(1), .kind(kind),
                  .is_after_request(kind inside {
                      DoneDataWrongBit, DoneDataReservedSource} ||
                      $urandom_range(1)));
      kind = kind.next();
    end while (kind != kind.first());
    write_early(.is_answer(0), .is_after_request(1), .kind(DoneDataExact));
  endtask

  // Control parity is adjusted to the change. With unchanged parity the
  // header of the write would already be invalid
  local static function bit [63:0] draw_flips(done_data_kind_e kind);
    message_header_s flips = 0;
    case (kind)
      DoneDataReservedBitSet: flips = draw_bit(reserved_bits());
      DoneDataWrongBit: flips = draw_bit(~(reserved_bits() | sender_bits()));
      DoneDataOtherSource:
        flips.source = SidebandLayerPhy ^ ($urandom_range(1) ?
            SidebandLayerAdapter : SidebandLayerManagementGateway);
      DoneDataReservedSource: begin
        bit [2:0] reserved[$] = '{0, 4, 5, 6, 7};
        flips.source =
            SidebandLayerPhy ^ reserved[$urandom_range(reserved.size() - 1)];
      end
      default: ;
    endcase
    flips.control_parity = ^flips;
    return flips;
  endfunction

  local static function bit [63:0] draw_bit(bit [63:0] allowed);
    int unsigned place;
    do place = $urandom_range(CONTROL_PARITY_BIT - 1);
    while (!allowed[place]);
    return 64'(1) << place;
  endfunction

  local static function bit [63:0] reserved_bits();
    message_header_s header = 0;
    header.reserved_high = '1;
    header.reserved_middle = '1;
    header.reserved_low = '1;
    return header;
  endfunction

  local static function bit [63:0] sender_bits();
    message_header_s header = 0;
    header.source = '1;
    return header;
  endfunction

  protected task write_early(bit is_answer, bit is_after_request,
                             done_data_kind_e kind);
    begin_training(is_answer, is_after_request, kind, PAUSE);
    judge_pause(is_answer, is_after_request, kind);
    #(TIME_TO_READ);
    cfg.remote.done_delay = 0;
    cfg.remote.done_answer_delay = 0;
    wait (control_vif.link_state !== LINK_IN_SBINIT);
    if (control_vif.link_state inside {LINK_IN_TRAINERROR, LINK_IN_RESET}) begin
      wait (env.remote.status.state == StateReset);
      leave_to_reset();
      start_training();
    end
    end_episode();
  endtask

  protected task begin_training(bit is_answer, bit is_after_request,
                                done_data_kind_e kind, realtime pause);
    bit [63:0] flips = draw_flips(kind);
    bit [4:0] tag;
    end_link();
    leave_to_reset();
    cfg.remote.done_delay = pause;

    // After its own request the valid response would hide how the design
    // handled the data
    cfg.remote.done_answer_delay =
        is_after_request || $urandom_range(1) ? pause : 0;
    wrong_bits = flips;
    wrong_kind = kind;
    env.remote.messages.plan_early_access(
        1, is_after_request, tag,
        is_answer ? remote_message_port::EarlyWriteDataIsDoneResp :
                    remote_message_port::EarlyWriteDataIsDoneReq, flips);
    start_training();
    wait (env.remote.messages.has_sent_early);
    wrong_bits = 0;
    writes.sample(is_answer, is_after_request, kind);
  endtask

  protected task end_episode();
    bring_up_link();
    exchange_data();
    env.adapter_messages.bus.sequencer.release_all();
  endtask

  // Wait ends once the design has left SBINIT, because a write may cause
  // the exit
  protected task judge_pause(bit is_answer, bit is_after_request,
                             done_data_kind_e kind);
    fork
      begin
        fork
          wait (control_vif.link_state !== LINK_IN_SBINIT);
          #(PAUSE);
        join_any
        disable fork;
      end
    join
    `uvm_info("early_write", $sformatf(
        "data like the %s, %s, %s the remote's request, the design's state %0d then",
        is_answer ? "answer" : "request", kind.name(),
        is_after_request ? "behind" : "before", control_vif.link_state), UVM_LOW)
    if (control_vif.link_state === LINK_IN_MBINIT)
      `uvm_error("data_not_taken_as_message",
          "expected the design in SBINIT or at its end, actual MBINIT")
  endtask
endclass
