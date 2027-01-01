// Proof helpers for the path of one kind of message that is due to the remote.
// It goes from its request on the port to the link manager, then to the queue,
// and is then sent. While the Link is present the message is always in one of
// these places.
module message_path_inv (
  input logic clk,
  input logic rst,

  // Link that the request belongs to is still present
  input logic alive,
  input logic owed,
  input logic [2:1] asked,

  // Link manager has received it
  input logic pending,
  input logic flag,
  input logic offered,
  input logic takes,
  input logic waits,
  input logic leaves,
  input logic owes,
  input logic started,
  input logic dropped,
  input logic moves
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  wire there = asked != '0 || pending || waits || leaves;

  assert_message_path_inv_there: assert property (owed && alive |-> there);

  assert_message_path_inv_lands: assert property (
      alive && asked[2] && owed |=>
        pending || waits || leaves || !owed || !alive
  );

  assert_message_path_inv_handed: assert property (
      alive && takes && offered |=> !pending || asked[2] || !alive
  );

  assert_message_path_inv_waits: assert property (
      alive && waits |=> waits || leaves || dropped || !alive
  );

  assert_message_path_inv_leaves: assert property (
      alive && leaves && owed |=> there || !owed || !alive
  );

  assert_message_path_inv_pending: assert property (alive && waits |-> owes);

  assert_message_path_inv_starts: assert property (
      alive && started && owed |=> there || !owed || !alive
  );

  // Flag of the sender for the last message clears soon after that message
  logic [2:0] flag_for;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      flag_for <= '0;
    end else begin
      flag_for <= !flag || waits || leaves ? '0 :
        flag_for + 3'(flag_for != '1);
    end
  end

  assert_message_path_inv_mark: assert property (alive |-> flag_for <= 3'd4);
  logic [2:0] leaves_for;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      leaves_for <= '0;
    end else begin
      leaves_for <= !leaves ? '0 :
        leaves_for + 3'(moves && leaves_for != '1);
    end
  end

  assert_message_path_inv_out: assert property (leaves |-> leaves_for <= 3'd4);

endmodule
