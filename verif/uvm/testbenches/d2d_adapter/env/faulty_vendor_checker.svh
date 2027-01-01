// Checker of the vendor registers with a planted fault. It reads one bit wrong,
// or its PHY counts two consecutive commands as one
class faulty_vendor_checker extends vendor_register_checker;
  local register_fault fault;
  local times_t given_before;

  `uvm_component_utils(faulty_vendor_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(register_fault)::get(this, "", "fault", fault))
      `uvm_fatal("no_fault", "no register_fault named fault")
    phy_report_vif.merges_pops = fault.kind == RegisterFaultMergesPops;
  endfunction

  protected virtual function void judge_read(vendor_register register,
                                             word_t data, user_e reader,
                                             realtime began);
    word_t flipped = data ^ wrong_bits(register, data);
    fault.moments += flipped != data;
    super.judge_read(register, flipped, reader, began);
    if (flipped != data) register.value = data;
  endfunction

  local function word_t wrong_bits(vendor_register register, word_t data);
    word_t held = register.held();
    vendor_event_e victim;
    case (fault.kind)
      RegisterFaultFillsEmptyWord:   return word_t'(register.is_empty());
      RegisterFaultHidesStatus:
        return lowest_of(data & register.mask_of(VendorFieldKindShown));
      RegisterFaultHidesLoggedError: return data & register.mask_of(VendorFieldKindLogged);
      RegisterFaultKeepsTakenJob:    return ~data & register.mask_of(VendorFieldKindJob);
      RegisterFaultKeepsOldVendorId:
        return register.address != ADAPTER_VENDOR_BASE ? 0 :
               (data ^ CONSORTIUM_ID) & VENDOR_ID_MASK;
      RegisterFaultChangesNeighbor:        victim = VendorEventUntouched;
      RegisterFaultLosesBusWrite:          victim = VendorEventWrittenOverBus;
      RegisterFaultLosesRemoteWrite:       victim = VendorEventWrittenByRemote;
      RegisterFaultLosesProtocolWrite:     victim = VendorEventWrittenByProtocol;
      RegisterFaultTakesRefusedWords:      victim = VendorEventRefusedFromRemote;
      RegisterFaultChangesTimerReset:      victim = VendorEventAfterReset;
      RegisterFaultForgetsControllerReset: victim = VendorEventAfterControllerReset;
      RegisterFaultChangesOtherBytes, RegisterFaultLosesPartOfField:
        victim = VendorEventPartlyWrittenOverBus;
      RegisterFaultLinkResetEndsTimer, RegisterFaultKeepsOverLinkReset:
        victim = VendorEventAfterLinkReset;
      RegisterFaultTakesWriteInReset, RegisterFaultLosesStickyWrite:
        victim = VendorEventWrittenInLinkReset;
      default: return 0;
    endcase
    if (register.last != victim) return 0;
    case (fault.kind)
      RegisterFaultTakesRefusedWords: return register.refused;
      RegisterFaultChangesOtherBytes: return lowest_of(held & ~register.enabled);
      RegisterFaultLosesPartOfField:  return lowest_of(held & register.split());
      RegisterFaultLinkResetEndsTimer, RegisterFaultLosesStickyWrite:
        return lowest_of(register.mask_of(VendorFieldKindHeldSticky));
      RegisterFaultKeepsOverLinkReset, RegisterFaultTakesWriteInReset:
        return lowest_of(register.mask_of(VendorFieldKindHeld));
      default:               return lowest_of(held);
    endcase
  endfunction

  protected virtual function times_t seen_commands();
    times_t seen = super.seen_commands();
    if (fault.kind == RegisterFaultLosesCommand)
      foreach (seen[i])
        if (seen[i] > given_before[i]) begin
          seen[i]--;
          fault.moments++;
          break;
        end
    if (fault.kind == RegisterFaultMergesPops) fault.moments = phy_report_vif.pops_merged;
    given_before = phy_report_vif.times_given;
    return seen;
  endfunction

  protected virtual function phy_choices_s seen_choices();
    phy_choices_s seen = super.seen_choices();
    if (fault.kind == RegisterFaultSwapsWordsInPhy) begin
      fault.moments += seen.tx_words != seen.rx_words;
      {seen.tx_words, seen.rx_words} = {seen.rx_words, seen.tx_words};
      return seen;
    end
    if (fault.kind != RegisterFaultHidesChoice) return seen;
    fault.moments++;
    return seen ^ phy_choices_s'(1) << $urandom_range($bits(seen) - 1);
  endfunction

  local function word_t lowest_of(word_t bits);
    return bits & (~bits + 1);
  endfunction
endclass
