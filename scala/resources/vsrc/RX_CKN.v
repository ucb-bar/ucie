// The N forwarded-clock bump's termination and ESD clamp (UCIE_RX_CJ/RX_CKN). `RES_ON` enables
// termination legs to VSS, as on an RX tile; neither does anything to a logic value, so the model
// is empty. The supplies VDD and VSS are not ports here.
module RX_CKN (
  input D2D_RX,
  input [5:0] RES_ON
);
endmodule
