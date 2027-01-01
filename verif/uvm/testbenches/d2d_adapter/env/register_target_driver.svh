// Models the registers. Their contents don't affect the Adapter, so an answer
// has random data and is sometimes a refusal
class register_target_driver extends uvm_component;
  virtual register_target_if register_target_vif;
  random_delay delay;
  int unsigned refusal_percent = 10;
  int unsigned failure_percent = 5;

  // Controls during a run. The registers accept no request, or they accept one
  // and don't answer it
  bit holds_requests;
  bit holds_answers;
  bit is_holding;

  `uvm_component_utils(register_target_driver)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    delay = random_delay::type_id::create("delay");
    delay.set_range(0, 20);
  endfunction

  virtual task run_phase(uvm_phase phase);
    forever begin
      show_idle();
      do @(register_target_vif.driver_cb); while (register_target_vif.driver_cb.reset !== 0);
      fork begin
        fork
          forever serve();
          @(register_target_vif.driver_cb iff register_target_vif.driver_cb.reset !== 0);
        join_any
        disable fork;
      end join
    end
  endtask

  local function void show_idle();
    is_holding = 0;
    register_target_vif.driver_cb.request_ready <= 0;
    register_target_vif.driver_cb.response_valid <= 0;
    register_target_vif.driver_cb.response <= '0;
  endfunction

  local task serve();
    target_request_s request;
    while (holds_requests) begin
      is_holding = register_target_vif.driver_cb.request_valid === 1;
      @(register_target_vif.driver_cb);
    end
    is_holding = 0;
    register_target_vif.driver_cb.request_ready <= 1;
    do @(register_target_vif.driver_cb);
    while (!(register_target_vif.driver_cb.request_valid === 1 &&
             register_target_vif.driver_cb.request_ready === 1));
    request = register_target_vif.driver_cb.request;
    register_target_vif.driver_cb.request_ready <= 0;
    repeat (delay.draw()) @(register_target_vif.driver_cb);
    is_holding = holds_answers;
    while (holds_answers) @(register_target_vif.driver_cb);
    is_holding = 0;
    register_target_vif.driver_cb.response <= answer(request);
    register_target_vif.driver_cb.response_valid <= 1;
    do @(register_target_vif.driver_cb);
    while (!(register_target_vif.driver_cb.response_valid === 1 &&
             register_target_vif.driver_cb.response_ready === 1));
    register_target_vif.driver_cb.response_valid <= 0;
  endtask

  // Data that a write returns has no meaning, and no checker may use it
  local function target_response_s answer(target_request_s request);
    answer.data = {$urandom(), $urandom()};
    answer.is_unsupported = happens(refusal_percent);
    answer.has_failed = !answer.is_unsupported && happens(failure_percent);
  endfunction
endclass
