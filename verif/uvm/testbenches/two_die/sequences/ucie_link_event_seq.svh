// Software's handling of the event that the link of one die came up or went
// down. It may clear the event and enable its interrupt or not, and then reads
// the status. The word also has error bits that a written 1 clears, and those
// have to remain set for other readers.
class ucie_link_event_seq extends ucie_sw_seq;
  localparam string LINK      = "raw_format_enable";
  localparam string CHANGED   = "link_status_changed";
  localparam string INTERRUPT = "link_status_changed_int_en";

  bit clears;
  bit sets_interrupt;
  bit interrupt_on;

  bit link_status;
  bit changed;

  `uvm_object_utils(ucie_link_event_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    uvm_reg_data_t value;
    if (sets_interrupt) write_field(INTERRUPT, INTERRUPT, interrupt_on);
    if (clears) begin
      read_word(LINK, value);
      value = regs.word(LINK).insert(value, "hw_auton_bw_changed", 0);
      value = regs.word(LINK).insert(value, "detected_corr_err", 0);
      value = regs.word(LINK).insert(value, "detected_uncorr_nonfatal", 0);
      value = regs.word(LINK).insert(value, "detected_uncorr_fatal", 0);
      write_word(LINK, regs.word(LINK).insert(value, CHANGED, 1));
    end
    read_word(LINK, value);
    link_status = field_of(value, LINK, "link_status");
    changed     = field_of(value, LINK, CHANGED);
  endtask
endclass
