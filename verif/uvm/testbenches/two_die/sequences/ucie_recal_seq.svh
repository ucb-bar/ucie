// Software recalibrates the receiver of one die while the link is up. The
// receiver itself doesn't change, so this only runs the exchange and leaves
// Track on for some time.
class ucie_recal_seq extends ucie_sw_seq;
  localparam string CTRL   = "train_sw_jobs_en";
  localparam string STATUS = "recal_rx_busy";
  localparam string AGREED = "phy_status_rsvd_2_0";
  localparam int    POLLS  = 4096;

  // Later by this many steps of 1/64 UI
  localparam int    ADJUST  = 4;
  localparam string RETRAIN = "LinkMgmt.RDI.Req.Retrain";

  // Far transmitter's answer to a request to move
  typedef enum logic [1:0] {
    RecalAnswerCompensated = 2'b01,
    RecalAnswerNotCompensated = 2'b10
  } recal_answer_e;

  // If clear, the request has to have no effect without the enable
  bit      enable    = 1;
  realtime hold_time = 1us;

  // Another sequence cuts the recalibration short, so its end can't be checked
  bit      only_start;

  // Hold time counts from a die's request for a retrain
  bit      in_retrain;

  `uvm_object_utils(ucie_recal_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    uvm_reg_data_t status;
    write_field(CTRL, "recal_rx_enable", enable);
    write_field(CTRL, "recal_rx_start", 1);
    if (only_start) return;
    if (!enable) begin
      #(hold_time);
      read_word(STATUS, status);
      if (field_of(status, STATUS, "recal_rx_busy"))
        `uvm_error("recal_enable", "a recalibration started without its enable")
      return;
    end
    wait_for("recal_rx_tracking", 1);
    if (in_retrain) wait_for_retrain();
    #(hold_time);
    if (cfg.tx_adjust) ask_to_move();
    write_field(CTRL, "recal_rx_finish", 1);
    wait_for("recal_rx_busy", 0);
    read_word(STATUS, status);
    if (field_of(status, STATUS, "recal_rx_timed_out"))
      `uvm_error("recal_timeout", "the recalibration ran out of time")
    write_field(CTRL, "recal_rx_enable", 0);
  endtask

  local task wait_for_retrain();
    realtime since = $realtime;
    while (!(cfg.log[0].sent_since(RETRAIN, since) ||
             cfg.log[1].sent_since(RETRAIN, since))) #(1ns);
  endtask

  // Both answers are valid, since the far transmitter doesn't have to move
  local task ask_to_move();
    uvm_reg_data_t agreed, answer;
    read_field(AGREED, "tarr_status", agreed);
    if (!agreed)
      `uvm_error("recal_adjust_off",
        "both dies offered the adjustment, it is off")
    write_field(CTRL, "recal_rx_adjust_value", ADJUST);
    write_field(CTRL, "recal_rx_adjust", 1);
    wait_for("recal_rx_adjust_pending", 0);
    read_field(STATUS, "recal_rx_adjust_status", answer);
    if (!(answer inside {RecalAnswerCompensated, RecalAnswerNotCompensated}))
      `uvm_error("recal_adjust_answer", $sformatf(
        "expected an answer to the request to move, actual %b", answer[1:0]))
  endtask

  local task wait_for(string field, bit wanted);
    uvm_reg_data_t value = !wanted;
    for (int i = 0; i < POLLS && value != wanted; i++)
      read_field(STATUS, field, value);
    if (value != wanted)
      `uvm_error("recal_stuck", $sformatf(
        "expected %s to read %b, it never did", field, wanted))
  endtask
endclass
