/**
 *
 * Name:
 *   bp_me_bedrock_register.sv
 *
 * Description:
 *   This module is used to interface a BP Stream interface to a general-purpose
 *   register read/write interface. The data is stored externally so that
 *   control/status registers can be controlled by this interface while
 *   retaining special semantics. Registers are assumed to be synchronous
 *   read/write which is compatible (although suboptimal) for asynchronous
 *   registers.
 *
 *   Registers are dwords, and support 64-bit and aligned 32-bit accesses. They are
 *   written as the response is accepted. By then the old value is available, for a
 *   32-bit write to keep the other word, or for an AMO to operate on and respond with.
 *
 */

`include "bp_common_defines.svh"
`include "bp_me_defines.svh"

module bp_me_bedrock_register
 import bp_common_pkg::*;
 import bp_me_pkg::*;
 #(parameter bp_params_e bp_params_p = e_bp_default_cfg
   `declare_bp_proc_params(bp_params_p)
   `declare_bp_bedrock_if_widths(paddr_width_p, lce_id_width_p, cce_id_width_p, did_width_p, lce_assoc_p)

   // The width of the registers. Currently, must all be the same.
   , parameter reg_data_width_p = dword_width_gp
   // The address width of the registers. For addresses less than paddr_width_p,
   //   the upper bits of the paddr are ignored for matching purposes
   , parameter reg_addr_width_p = paddr_width_p
   // The size of the register
   , parameter reg_size_width_p = `BSG_WIDTH(`BSG_SAFE_CLOG2(reg_data_width_p/8))
   // The number of registers to control
   , parameter els_p = 1
   // Mask of the AMOs to perform, indexed by subop. LR/SC are not supported
   , parameter [31:0] amo_support_p = '0

   // We would like to use unpacked here, but Verilator 4.202 does not support it
   // Unsupported tristate construct: INITITEM
   //// An unpacked array of int register base addresses
   ////   e.g. localparam int base_addr_lp [1:0] = '{0xf00bad, 0x00cafe}
   //// Can also accept pattern matches such as 0x8???
   //, parameter int base_addr_p [els_p-1:0] = '{0}
   // An exact address only matches accesses to the start of its register. For accesses to any
   //   part of it, use a pattern that leaves the low bits open
   , parameter [els_p-1:0][reg_addr_width_p-1:0] base_addr_p = '0
   )
  (input                                            clk_i
   , input                                          reset_i

   // Network-side BP-Stream interface
   , input [mem_fwd_header_width_lp-1:0]            mem_fwd_header_i
   , input [bedrock_fill_width_p-1:0]               mem_fwd_data_i
   , input                                          mem_fwd_v_i
   , output logic                                   mem_fwd_ready_and_o

   , output logic [mem_rev_header_width_lp-1:0]     mem_rev_header_o
   , output logic [bedrock_fill_width_p-1:0]        mem_rev_data_o
   , output logic                                   mem_rev_v_o
   , input                                          mem_rev_ready_and_i


   // Synchronous register read/write interface.
   // Actually 1rw, but expose both ports to prevent unnecessary and gates
   // Assume latch last read behavior at registers, and do not have
   //   unnecessary read/writes. This could be parameterizable, but requires
   //   a read register in this module to do and maintain helpfulness
   , output logic [els_p-1:0]                       r_v_o
   , output logic [els_p-1:0]                       w_v_o
   , output logic [reg_addr_width_p-1:0]            addr_o
   , output logic [reg_size_width_p-1:0]            size_o
   , output logic [reg_data_width_p-1:0]            data_o
   , input [els_p-1:0][reg_data_width_p-1:0]        data_i
   );

  if (reg_data_width_p != 64) $error("BedRock interface data width must be 64-bits");
  `declare_bp_bedrock_if(paddr_width_p, lce_id_width_p, cce_id_width_p, did_width_p, lce_assoc_p);
  `bp_cast_i(bp_bedrock_mem_fwd_header_s, mem_fwd_header);
  `bp_cast_o(bp_bedrock_mem_rev_header_s, mem_rev_header);

  bp_bedrock_mem_fwd_header_s mem_fwd_header_li;
  logic [bedrock_fill_width_p-1:0] mem_fwd_data_li;
  logic mem_fwd_v_li, mem_fwd_yumi_li;
  bsg_one_fifo
   #(.width_p($bits(bp_bedrock_mem_fwd_header_s)+bedrock_fill_width_p))
   fwd_fifo
    (.clk_i(clk_i)
     ,.reset_i(reset_i)

     ,.data_i({mem_fwd_data_i, mem_fwd_header_cast_i})
     ,.v_i(mem_fwd_v_i)
     ,.ready_and_o(mem_fwd_ready_and_o)

     ,.data_o({mem_fwd_data_li, mem_fwd_header_li})
     ,.v_o(mem_fwd_v_li)
     ,.yumi_i(mem_fwd_yumi_li)
     );

  logic v_r;
  wire wr_not_rd = mem_fwd_header_li.msg_type == e_bedrock_mem_wr;
  // AMOs without a destination register are sent as writes
  wire amo_op = (mem_fwd_header_li.msg_type inside {e_bedrock_mem_wr, e_bedrock_mem_amo})
                & (mem_fwd_header_li.subop != e_bedrock_store);
  wire amo_not_rd = amo_op & amo_support_p[mem_fwd_header_li.subop];
  wire partial_not_full = mem_fwd_header_li.size < e_bedrock_msg_size_8;
  wire v_n = mem_fwd_v_li & ~v_r;
  logic [els_p-1:0] r_v_r;
  bsg_dff_reset_set_clear
   #(.width_p(1+els_p), .clear_over_set_p(1))
   v_reg
    (.clk_i(clk_i)
     ,.reset_i(reset_i)
     // We also track reads which don't match to prevent deadlock
     ,.set_i({v_n, r_v_o})
     ,.clear_i({(els_p+1){mem_fwd_yumi_li}})
     ,.data_o({v_r, r_v_r})
     );

  // Read data is used from the cycle after r_v_o until the response is accepted. So registers
  //   can be synchronous read, but have to latch the last read
  logic [reg_data_width_p-1:0] rdata_lo;
  bsg_mux_one_hot
   #(.width_p(reg_data_width_p), .els_p(els_p))
   rmux_oh
    (.data_i(data_i)
     ,.sel_one_hot_i(r_v_r)
     ,.data_o(rdata_lo)
     );

  logic [els_p-1:0] addr_match;
  wire reg_write = mem_fwd_yumi_li & (wr_not_rd | amo_not_rd);
  wire reg_read  = mem_fwd_v_li & ~v_r & (~wr_not_rd | amo_not_rd | partial_not_full);
  wire [reg_addr_width_p-1:0] reg_addr = mem_fwd_header_li.addr;
  wire [reg_size_width_p-1:0] reg_size = mem_fwd_header_li.size;
  for (genvar i = 0; i < els_p; i++)
    begin : abcd
        assign addr_match[i] = (reg_addr inside {base_addr_p[i]});
    end

  // BedRock data is at the LSB, whichever part of the register it is for
  localparam data_bytes_lp = reg_data_width_p>>3;
  localparam sel_width_lp = `BSG_SAFE_CLOG2(data_bytes_lp);
  localparam size_width_lp = `BSG_SAFE_CLOG2(sel_width_lp);
  bsg_bus_pack
   #(.in_width_p(reg_data_width_p), .out_width_p(bedrock_fill_width_p))
   rev_bus_pack
    (.data_i(rdata_lo)
     ,.sel_i(reg_addr[0+:sel_width_lp])
     ,.size_i(reg_size[0+:size_width_lp])
     ,.data_o(mem_rev_data_o)
     );

  // Replicated words compare as words do, and the low word of their sum is right. So AMOs of
  //   either size share the operators
  wire [reg_data_width_p-1:0] fwd_data = mem_fwd_data_li[0+:reg_data_width_p];
  wire [reg_data_width_p-1:0] amo_reg = partial_not_full ? {2{fwd_data[0+:word_width_gp]}} : fwd_data;
  wire [reg_data_width_p-1:0] amo_mem = mem_rev_data_o[0+:reg_data_width_p];
  logic [reg_data_width_p-1:0] amo_result;
  always_comb
    // Like bsg_cache, but with the support bit in the items. It is constant there, so constant
    //   folding removes the unsupported operators
    unique case ({1'b1, mem_fwd_header_li.subop})
      {amo_support_p[e_bedrock_amoswap], e_bedrock_amoswap}: amo_result = amo_reg;
      {amo_support_p[e_bedrock_amoand] , e_bedrock_amoand }: amo_result = amo_reg & amo_mem;
      {amo_support_p[e_bedrock_amoor]  , e_bedrock_amoor  }: amo_result = amo_reg | amo_mem;
      {amo_support_p[e_bedrock_amoxor] , e_bedrock_amoxor }: amo_result = amo_reg ^ amo_mem;
      {amo_support_p[e_bedrock_amoadd] , e_bedrock_amoadd }: amo_result = amo_reg + amo_mem;
      {amo_support_p[e_bedrock_amomin] , e_bedrock_amomin }: amo_result = ($signed(amo_reg) < $signed(amo_mem)) ? amo_reg : amo_mem;
      {amo_support_p[e_bedrock_amomax] , e_bedrock_amomax }: amo_result = ($signed(amo_reg) > $signed(amo_mem)) ? amo_reg : amo_mem;
      {amo_support_p[e_bedrock_amominu], e_bedrock_amominu}: amo_result = (amo_reg < amo_mem) ? amo_reg : amo_mem;
      {amo_support_p[e_bedrock_amomaxu], e_bedrock_amomaxu}: amo_result = (amo_reg > amo_mem) ? amo_reg : amo_mem;
      default                                              : amo_result = '0;
    endcase

  // Replicated data is in place for any part of the register, and the rest keeps its value
  logic [reg_data_width_p-1:0] wdata_lo, reg_data;
  bsg_bus_pack
   #(.in_width_p(reg_data_width_p))
   fwd_bus_pack
    (.data_i(amo_not_rd ? amo_result : fwd_data)
     ,.sel_i('0)
     ,.size_i(reg_size[0+:size_width_lp])
     ,.data_o(wdata_lo)
     );

  wire [data_bytes_lp-1:0] wmask =
    data_bytes_lp'(((1 << (1 << reg_size)) - 1) << reg_addr[0+:sel_width_lp]);
  bsg_mux_segmented
   #(.segments_p(data_bytes_lp), .segment_width_p(8))
   wdata_mux
    (.data0_i(rdata_lo)
     ,.data1_i(wdata_lo)
     ,.sel_i(wmask)
     ,.data_o(reg_data)
     );

  assign r_v_o = {els_p{reg_read}} & addr_match;
  assign w_v_o = {els_p{reg_write}} & addr_match;
  assign addr_o = reg_addr;
  assign size_o = reg_size;
  assign data_o = reg_data;

  assign mem_rev_header_cast_o = mem_fwd_header_li;
  assign mem_rev_v_o = v_r;
  assign mem_fwd_yumi_li = mem_rev_ready_and_i & mem_rev_v_o;

  // synopsys translate_off
  always_ff @(negedge clk_i)
    begin
      assert(reset_i !== '0 || ~mem_fwd_v_li || (|addr_match))
        else $error("Command to non-existent register: %x", addr_o);
      assert(reset_i !== '0 || ~mem_fwd_v_li || ~amo_op || amo_not_rd)
        else $error("Unsupported AMO %0d: %x", mem_fwd_header_li.subop, addr_o);
    end
  // synopsys translate_on

endmodule

