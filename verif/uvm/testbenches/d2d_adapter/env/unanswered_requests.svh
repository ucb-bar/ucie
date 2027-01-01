// Mailbox requests that the remote never answered. Their credits were returned,
// but their tags stay in use until an answer arrives or the link ends
class unanswered_requests extends uvm_object;
  localparam int unsigned TAGS = 32;

  sideband_packet requests[$];

  `uvm_object_utils(unanswered_requests)

  function new(string name = "");
    super.new(name);
  endfunction

  function bit is_full();
    return requests.size() >= TAGS;
  endfunction

  // Stall leaves the request open
  function sideband_packet pick(bit stays);
    int index = $urandom_range(requests.size() - 1);
    pick = requests[index];
    if (!stays) requests.delete(index);
  endfunction

  task forget_with_link(layer_link_status link);
    forever begin
      wait (layer_types_pkg::is_link_down(link.status));
      requests.delete();
      wait (!layer_types_pkg::is_link_down(link.status));
    end
  endtask
endclass
