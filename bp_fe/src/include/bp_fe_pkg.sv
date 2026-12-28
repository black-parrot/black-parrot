
package bp_fe_pkg;

  // Last halfword of the lower half of the Sv39 PC range: a 32-bit instruction
  //   here has its second half where no FE PC reaches
  localparam straddle_pc_gp = 39'h3f_ffff_fffe;

  `include "bp_fe_icache_pkgdef.svh"
  `include "bp_fe_pc_gen_pkgdef.svh"

endpackage

