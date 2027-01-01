// Random requests of the user and of software until stop() is called. A request
// may be removed before any response is possible.
class protocol_user_random_sequence extends uvm_sequence #(protocol_user_item);
  localparam int unsigned BURST_WORDS_MOST = 20;
  localparam int unsigned PULSE_CLOCKS_MOST = 30;

  // Percentage of changed requests that request a link that is up
  localparam int unsigned WANTS_LINK_PERCENT = 85;

  int unsigned sleep_most = 1000;
  int unsigned request_sleep_most = 1500;

  local bit is_stopped;

  `uvm_object_utils(protocol_user_random_sequence)

  function new(string name = "");
    super.new(name);
  endfunction

  function void stop();
    is_stopped = 1;
  endfunction

  virtual task body();
    fork
      while (!is_stopped) send_burst();
      while (!is_stopped) change_active();
      while (!is_stopped) ask_for_other();
      while (!is_stopped) change_enables();
    join
  endtask

  local task pause(int unsigned most = sleep_most);
    #($urandom_range(most) * 1ns);
  endtask

  // Word remains offered while the link is down, so this task doesn't wait
  // for it
  local task send_burst();
    protocol_user_item last;
    repeat ($urandom_range(BURST_WORDS_MOST)) begin
      last = make_item(UserOperationSendWord);
      give(last);
    end
    if (last != null)
      fork
        last.wait_finished();
        wait (is_stopped);
      join_any
    disable fork;
    pause();
  endtask

  local task change_active();
    protocol_user_item item = make_item(UserOperationSetRequest);
    pause(request_sleep_most);
    item.request = UserRequestActive;
    item.level = happens(WANTS_LINK_PERCENT);
    give(item);
  endtask

  // Request lasts from a single clock to longer than the link needs for a
  // response
  local task ask_for_other();
    protocol_user_item item = make_item(UserOperationSetRequest);
    pause(request_sleep_most);
    item.request = user_request_e'($urandom_range(UserRequestLinkError, UserRequestRetrain));
    item.level = 1;
    item.clocks = $urandom_range(1)
                  ? $urandom_range(PULSE_CLOCKS_MOST, 1)
                  : $urandom_range(request_sleep_most, 1);
    give(item);
  endtask

  local task change_enables();
    pause();
    give(make_item(UserOperationSetEnables));
  endtask

  local function protocol_user_item make_item(user_operation_e operation);
    protocol_user_item item = protocol_user_item::type_id::create("item");
    if (!item.randomize() with {this.operation == local::operation;})
      `uvm_fatal("randomize", operation.name())
    return item;
  endfunction

  local task give(protocol_user_item item);
    start_item(item);
    finish_item(item);
  endtask
endclass
