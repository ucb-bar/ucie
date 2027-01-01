// "training" bit of Link Status, shared by two checkers

package link_status_pkg;
  import spec_fdi_pkg::*;
  import spec_ltsm_pkg::*;

  // "Link is training or retraining". Software treats the fall of this bit as
  // the end of the retraining, so it stays set until RDI and FDI have left
  // Retrain, also after a PHY failure. A failed training has completed, "with
  // either success or error".
  function automatic logic link_trains(
      logic [3:0] lt_state, logic [3:0] rdi_sts, logic [3:0] fdi_sts);
    return STS_RETRAIN inside {rdi_sts, fdi_sts} ||
      lt_state inside {LT_SBINIT, LT_MBINIT, LT_MBTRAIN, LT_LINKINIT,
                       LT_PHYRETRAIN};
  endfunction

endpackage
