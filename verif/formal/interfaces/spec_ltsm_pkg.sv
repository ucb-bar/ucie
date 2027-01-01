// States of the Link training state machine and the transitions between
// them. The state codes belong to this design, and the transitions are those of
// the spec.

package spec_ltsm_pkg;

  localparam logic [3:0] LT_RESET = 4'd0, LT_SBINIT = 4'd1, LT_MBINIT = 4'd2,
    LT_MBTRAIN = 4'd3, LT_LINKINIT = 4'd4, LT_ACTIVE = 4'd5,
    LT_PHYRETRAIN = 4'd6, LT_TRAINERROR = 4'd7, LT_L1_L2 = 4'd8;

  function automatic logic lt_arc(logic [3:0] from, logic [3:0] to);
    case (from)
      LT_RESET: return to inside {LT_SBINIT, LT_TRAINERROR};
      LT_SBINIT: return to inside {LT_MBINIT, LT_TRAINERROR};
      LT_MBINIT: return to inside {LT_MBTRAIN, LT_TRAINERROR};
      LT_MBTRAIN: begin
        return to inside {LT_LINKINIT, LT_PHYRETRAIN, LT_TRAINERROR};
      end
      LT_LINKINIT: return to inside {LT_ACTIVE, LT_TRAINERROR};
      LT_ACTIVE: return to inside {LT_PHYRETRAIN, LT_L1_L2, LT_TRAINERROR};
      LT_PHYRETRAIN: return to inside {LT_MBTRAIN, LT_TRAINERROR};
      LT_TRAINERROR: return to == LT_RESET;
      LT_L1_L2: return to inside {LT_MBTRAIN, LT_RESET, LT_TRAINERROR};
      default: return 1'b0;
    endcase
  endfunction

endpackage
