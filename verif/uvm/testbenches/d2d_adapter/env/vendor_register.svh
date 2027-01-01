typedef enum int {
  VendorEventUntouched,
  VendorEventWrittenOverBus,
  VendorEventPartlyWrittenOverBus,
  VendorEventWrittenByRemote,
  VendorEventRefusedFromRemote,
  VendorEventWrittenByProtocol,
  VendorEventAfterReset,
  VendorEventAfterControllerReset,
  VendorEventAfterLinkReset,
  VendorEventWrittenInLinkReset
} vendor_event_e;

// Reaction of a field to a write, and whether it keeps its value through a link
// reset. A field for this die ignores a write of the remote. A command reads 0,
// but the one that starts a job reads 1 until the PHY accepts it. Logged fields
// are set by hardware, and status fields can't be written
typedef enum int {
  VendorFieldKindHeldSticky,
  VendorFieldKindHeldForThisDie,
  VendorFieldKindHeld,
  VendorFieldKindCommand,
  VendorFieldKindJob,
  VendorFieldKindLogged,
  VendorFieldKindShown
} vendor_field_kind_e;

// One word of the vendor registers with its expected value
class vendor_register;
  localparam int unsigned WORD_BITS = link_register::WORD_BITS;
  localparam int unsigned BYTE_BITS = link_register::BYTE_BITS;
  typedef bit [WORD_BITS-1:0] word_t;
  typedef struct {
    word_t              mask;
    vendor_field_kind_e kind;
  } field_t;

  bit [ADDRESS_BITS-1:0] address;
  word_t                 start;
  word_t                 value;

  // 0 for bits whose write coincided with a link reset or a change by hardware
  word_t known = '1;

  // Part of these bits that a write at an edge of the link reset left open
  word_t met_reset;

  // Last event of the register since its last read
  vendor_event_e last = VendorEventAfterReset;

  // Bits enabled in the last write
  word_t enabled;

  // Last change that the remote tried to make in the fields of this die
  word_t refused;

  local field_t fields[$];

  function new(bit [ADDRESS_BITS-1:0] address, word_t start = 0);
    this.address = address;
    this.start = start;
    value = start;
  endfunction

  function void add(int unsigned lowest, int unsigned width,
                    vendor_field_kind_e kind);
    word_t mask = word_t'('1) >> WORD_BITS - width;
    fields.push_back('{mask << lowest, kind});
  endfunction

  function word_t mask_of(vendor_field_kind_e kind);
    foreach (fields[i]) if (fields[i].kind == kind) mask_of |= fields[i].mask;
  endfunction

  // Map describes no field here
  function bit is_empty();
    return fields.size() == 0 && start == 0;
  endfunction

  function word_t held();
    return mask_of(VendorFieldKindHeld) | mask_of(VendorFieldKindHeldSticky) |
        mask_of(VendorFieldKindHeldForThisDie);
  endfunction

  function word_t kept_in_link_reset();
    return mask_of(VendorFieldKindHeldSticky) | mask_of(VendorFieldKindHeldForThisDie) |
           mask_of(VendorFieldKindLogged) | mask_of(VendorFieldKindShown);
  endfunction

  function void clear();
    value = start;
    known = '1;
    met_reset = '0;
    last = VendorEventAfterReset;
  endfunction

  // Reset of the controller keeps every written field, and also a waiting job
  function void outlast_reset();
    last = VendorEventAfterControllerReset;
  endfunction

  function void clear_link();
    word_t sticky = kept_in_link_reset();
    value = value & sticky | start & ~sticky;
    known |= ~sticky;
    met_reset &= sticky;
    last = VendorEventAfterLinkReset;
  endfunction

  local static function word_t bytes_of(word_t bits);
    for (int unsigned i = 0; i < WORD_BITS; i += BYTE_BITS)
      if (bits[i +: BYTE_BITS] != 0) bytes_of[i +: BYTE_BITS] = '1;
  endfunction

  // Written bits of fields that also have bytes that weren't written
  function word_t split();
    foreach (fields[i])
      if ((bytes_of(fields[i].mask) & ~enabled) != 0)
        split |= fields[i].mask & enabled;
  endfunction

  // Enabled bytes are new and the others keep their value, even within one
  // field. During a link reset a field that isn't sticky keeps its start value.
  // If the write coincided with an edge of the reset the value is unknown
  function void write(word_t data, word_t enabled, vendor_event_e by,
                      bit in_link_reset, bit met_edge);
    this.enabled = enabled;
    last = in_link_reset && !met_edge ? VendorEventWrittenInLinkReset : by;
    if (by == VendorEventWrittenByRemote && mask_of(VendorFieldKindHeldForThisDie) != 0) begin
      last = VendorEventRefusedFromRemote;
      refused = (value ^ data) & enabled & mask_of(VendorFieldKindHeldForThisDie);
    end
    foreach (fields[i]) begin
      word_t taken = fields[i].mask & enabled;
      if (fields[i].kind == VendorFieldKindHeldForThisDie && by == VendorEventWrittenByRemote)
        continue;
      if (in_link_reset && !met_edge && fields[i].kind == VendorFieldKindHeld) continue;
      if ((in_link_reset || met_edge) &&
          fields[i].kind inside {VendorFieldKindHeld, VendorFieldKindCommand,
                                 VendorFieldKindJob}) begin
        known &= ~taken;
        if (met_edge) met_reset |= taken;
        continue;
      end
      case (fields[i].kind)
        VendorFieldKindHeld, VendorFieldKindHeldSticky, VendorFieldKindHeldForThisDie: begin
          value = value & ~taken | data & taken;
          known |= taken;
          met_reset &= ~taken;
        end
        VendorFieldKindJob:    value |= data & taken;
        VendorFieldKindLogged: value &= ~(data & taken);
        default:               ;
      endcase
    end
  endfunction

  // Only a change by hardware can make the value differ from the expected one
  function void note_read(word_t data);
    value = data;
    known = '1;
    met_reset = '0;
    last = VendorEventUntouched;
  endfunction
endclass
