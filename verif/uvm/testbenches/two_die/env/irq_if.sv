// Level interrupts of one die at its chip boundary
interface irq_if;
  logic link_event;
  logic link_error;
  logic training;
  logic pl_error;
endinterface
