`ifndef BP_COMMON_ADDR_DEFINES_SVH
`define BP_COMMON_ADDR_DEFINES_SVH

  `define declare_bp_memory_map(paddr_width_mp, daddr_width_mp) \
    typedef struct packed                                           \
    {                                                               \
      logic [paddr_width_mp-daddr_width_mp-1:0] hio;                \
      logic [daddr_width_mp-1:0]                daddr;              \
    }  bp_global_addr_s;                                            \
                                                                    \
    typedef struct packed                                           \
    {                                                               \
      logic [paddr_width_mp-tile_id_width_gp-dev_id_width_gp-dev_addr_width_gp-1:0] \
                                     nonlocal;         \
      logic [tile_id_width_gp-1:0]   tile;             \
      logic [dev_id_width_gp-1:0]    dev;              \
      logic [dev_addr_width_gp-1:0]  addr;             \
    }  bp_local_addr_s

  `define bp_addr_is_aligned(addr_mp, num_bytes_mp) \
    (!(|{ addr_mp[$clog2(num_bytes_mp)-1:0] }))

  `define bp_addr_align(addr_mp, num_bytes_mp) \
    ((addr_mp >> $clog2(num_bytes_mp)) << $clog2(num_bytes_mp))

  // An address that is invalid both as a physical address and as an Sv39
  //   virtual address: bits 63:vaddr_width set, bit vaddr_width-1 clear and the
  //   low bits kept. The privileged spec lets xepc and xtval hold it in place of
  //   any other invalid address
  `define bp_invalid_addr(addr_mp, vaddr_width_mp) \
    {{(64-vaddr_width_mp){1'b1}}, 1'b0, addr_mp[0+:vaddr_width_mp-1]}

  // PCs are vaddr_width bits, sign-extended to 64. Bit 0 of a PC is always 0
  //   (instructions are 2-byte aligned), so it marks a PC whose address doesn't
  //   fit: a jump, return or sequential target whose bits 63:vaddr_width-1 are
  //   not all equal. The FE faults on a marked PC, and it reads back as
  //   bp_invalid_addr of the target
  `define bp_addr_to_pc(addr_mp, vaddr_width_mp) \
    {addr_mp[vaddr_width_mp-1:1], (~&addr_mp[63:vaddr_width_mp-1] & |addr_mp[63:vaddr_width_mp-1])}

  `define bp_pc_to_addr(pc_mp, vaddr_width_mp) \
    (pc_mp[0] \
     ? {{(64-vaddr_width_mp){1'b1}}, 1'b0, pc_mp[vaddr_width_mp-2:1], 1'b0} \
     : `BSG_SIGN_EXTEND(pc_mp, 64))

`endif

