// One access that reached the registers, with their answer
class register_target_access extends uvm_sequence_item;
  target_request_s request;
  target_response_s response;

  `uvm_object_utils(register_target_access)

  function new(string name = "");
    super.new(name);
  endfunction

  virtual function string convert2string();
    return $sformatf({"%s of %s, %0d bit offset 0x%0h be 0x%0h data 0x%0h ",
                      "answer %p"},
                     request.is_write ? "write" : "read",
                     request.is_remote ? "the remote" : "this die",
                     request.is_64_bit ? 64 : 32, request.offset,
                     request.byte_enable, request.data, response);
  endfunction
endclass
