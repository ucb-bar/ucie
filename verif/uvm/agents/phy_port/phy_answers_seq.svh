// Provides new response times to the PHY for the whole run
class phy_answers_seq extends uvm_sequence #(phy_answer_item);
  phy_port_cfg cfg;

  `uvm_object_utils(phy_answers_seq)

  function new(string name = "");
    super.new(name);
  endfunction

  task body();
    forever begin
      req     = phy_answer_item::type_id::create("answer");
      req.cfg = cfg;
      start_item(req);

      // Randomized when the PHY requests them, so that a change by the test
      // applies immediately
      if (!req.randomize())
        `uvm_fatal("randomize_failed", "no times for an answer of the PHY")
      finish_item(req);
    end
  endtask
endclass
