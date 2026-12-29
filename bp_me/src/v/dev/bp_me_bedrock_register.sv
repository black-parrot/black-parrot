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
 *   Registers are dword-aligned and support 64-bit and naturally aligned 32-bit
 *   accesses. A 32-bit read returns the addressed word. A write smaller than a
 *   dword is a read-modify-write: r_v_o reads the register, then w_v_o writes it
 *   on the next cycle with the addressed word replaced, so data_o is always a
 *   full register value. This relies on write data being replicated across the
 *   dword. Memories narrower than a dword must replicate their read data and
 *   select their write data with addr_o.
 *
 *   With amo_support_p, 32 and 64-bit atomics read the register like a load and
 *   write the result when the response is accepted, so the register must hold its
 *   read data until then. There is one LR reservation, on the last LR's address,
 *   which any write, AMO or SC clears. Otherwise, atomics are treated as reads.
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
   // Whether to perform atomics, or treat them as reads
   , parameter amo_support_p = 0

   // We would like to use unpacked here, but Verilator 4.202 does not support it
   // Unsupported tristate construct: INITITEM
   //// An unpacked array of int register base addresses
   ////   e.g. localparam int base_addr_lp [1:0] = '{0xf00bad, 0x00cafe}
   //// Can also accept pattern matches such as 0x8???
   //, parameter int base_addr_p [els_p-1:0] = '{0}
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

  logic v_r, rmw_r;
  wire wr_not_rd = mem_fwd_header_li.msg_type == e_bedrock_mem_wr;
  wire rd_not_wr = mem_fwd_header_li.msg_type == e_bedrock_mem_rd;
  // Writes smaller than a register spend a cycle reading it first
  wire partial_not_full = mem_fwd_header_li.size < e_bedrock_msg_size_8;
  wire rmw_n = mem_fwd_v_li & ~v_r & ~rmw_r & wr_not_rd & partial_not_full;
  wire v_n = mem_fwd_v_li & ~v_r & ~rmw_n;
  logic [els_p-1:0] r_v_r;
  bsg_dff_reset_set_clear
   #(.width_p(2+els_p), .clear_over_set_p(1))
   v_reg
    (.clk_i(clk_i)
     ,.reset_i(reset_i)
     // We also track reads which don't match to prevent deadlock
     ,.set_i({v_n, rmw_n, r_v_o})
     ,.clear_i({(els_p+2){mem_fwd_yumi_li}})
     ,.data_o({v_r, rmw_r, r_v_r})
     );

  logic [reg_data_width_p-1:0] rdata_lo;
  bsg_mux_one_hot
   #(.width_p(reg_data_width_p), .els_p(els_p))
   rmux_oh
    (.data_i(data_i)
     ,.sel_one_hot_i(r_v_r)
     ,.data_o(rdata_lo)
     );

  logic [els_p-1:0] addr_match;
  wire reg_write = v_n &  wr_not_rd;
  wire reg_read  = rmw_n | (v_n & ~wr_not_rd);
  wire [reg_addr_width_p-1:0] reg_addr = mem_fwd_header_li.addr;
  wire [reg_size_width_p-1:0] reg_size = mem_fwd_header_li.size;
  // Either word of a register matches its base address
  localparam reg_offset_width_lp = `BSG_SAFE_CLOG2(reg_data_width_p/8);
  wire [reg_addr_width_p-1:0] dword_addr =
    {reg_addr[reg_addr_width_p-1:reg_offset_width_lp], reg_offset_width_lp'(0)};
  for (genvar i = 0; i < els_p; i++)
    begin : abcd
        assign addr_match[i] = (dword_addr inside {base_addr_p[i]});
    end

  localparam reg_words_lp = reg_data_width_p/word_width_gp;
  localparam word_offset_width_lp = `BSG_SAFE_CLOG2(word_width_gp/8);
  wire word_sel_li = reg_addr[word_offset_width_lp];

  logic amo_w_v_lo, sc_v_lo, sc_fail_lo;
  logic [reg_data_width_p-1:0] wdata_li;
  if (amo_support_p)
    begin : amo
      wire amo_v_li = mem_fwd_header_li.msg_type == e_bedrock_mem_amo;
      wire lr_v_li = amo_v_li & (mem_fwd_header_li.subop == e_bedrock_amolr);
      wire sc_v_li = amo_v_li & (mem_fwd_header_li.subop == e_bedrock_amosc);

      logic resv_v_r;
      logic [reg_addr_width_p-1:0] resv_addr_r;
      bsg_dff_reset_en
       #(.width_p(1+reg_addr_width_p))
       resv_reg
        (.clk_i(clk_i)
         ,.reset_i(reset_i)
         ,.en_i(mem_fwd_yumi_li & (amo_v_li | wr_not_rd))

         ,.data_i({lr_v_li, reg_addr})
         ,.data_o({resv_v_r, resv_addr_r})
         );
      wire sc_success = resv_v_r & (resv_addr_r == reg_addr);

      // Shift words to the high bits, to share the operators between 32 and 64-bit atomics
      wire [word_width_gp-1:0] mem_word = rdata_lo[word_width_gp*word_sel_li+:word_width_gp];
      wire [word_width_gp-1:0] reg_word = mem_fwd_data_li[0+:word_width_gp];
      wire [reg_data_width_p-1:0] amo_mem_li =
        partial_not_full ? {mem_word, word_width_gp'(0)} : rdata_lo;
      wire [reg_data_width_p-1:0] amo_reg_li =
        partial_not_full ? {reg_word, word_width_gp'(0)} : mem_fwd_data_li[0+:reg_data_width_p];

      logic [reg_data_width_p-1:0] alu_result;
      always_comb
        unique case (mem_fwd_header_li.subop)
          e_bedrock_amosc
          ,e_bedrock_amoswap: alu_result = amo_reg_li;
          e_bedrock_amoand  : alu_result = amo_reg_li & amo_mem_li;
          e_bedrock_amoor   : alu_result = amo_reg_li | amo_mem_li;
          e_bedrock_amoxor  : alu_result = amo_reg_li ^ amo_mem_li;
          e_bedrock_amoadd  : alu_result = amo_reg_li + amo_mem_li;
          e_bedrock_amomin  : alu_result = ($signed(amo_reg_li) < $signed(amo_mem_li)) ? amo_reg_li : amo_mem_li;
          e_bedrock_amomax  : alu_result = ($signed(amo_reg_li) > $signed(amo_mem_li)) ? amo_reg_li : amo_mem_li;
          e_bedrock_amominu : alu_result = (amo_reg_li < amo_mem_li) ? amo_reg_li : amo_mem_li;
          e_bedrock_amomaxu : alu_result = (amo_reg_li > amo_mem_li) ? amo_reg_li : amo_mem_li;
          default           : alu_result = amo_mem_li;
        endcase
      wire [reg_data_width_p-1:0] amo_result =
        partial_not_full ? {reg_words_lp{alu_result[reg_data_width_p-1-:word_width_gp]}} : alu_result;

      // Write as the response is accepted, so that the response holds the old value until then
      assign amo_w_v_lo = mem_fwd_yumi_li & amo_v_li & ~lr_v_li & (~sc_v_li | sc_success);
      assign sc_v_lo    = sc_v_li;
      assign sc_fail_lo = ~sc_success;
      assign wdata_li   = amo_v_li ? amo_result : mem_fwd_data_li[0+:reg_data_width_p];
    end
  else
    begin : no_amo
      assign amo_w_v_lo = 1'b0;
      assign sc_v_lo    = 1'b0;
      assign sc_fail_lo = 1'b0;
      assign wdata_li   = mem_fwd_data_li[0+:reg_data_width_p];
    end

  // Merge the addressed word of a partial write into the current register value
  wire [reg_words_lp-1:0] word_mask_li = partial_not_full ? (reg_words_lp'(1) << word_sel_li) : '1;
  logic [reg_data_width_p-1:0] reg_data;
  bsg_mux_segmented
   #(.segments_p(reg_words_lp), .segment_width_p(word_width_gp))
   wdata_mux
    (.data0_i(rdata_lo)
     ,.data1_i(wdata_li)
     ,.sel_i(word_mask_li)
     ,.data_o(reg_data)
     );

  assign r_v_o = {els_p{reg_read}} & addr_match;
  assign w_v_o = {els_p{reg_write | amo_w_v_lo}} & addr_match;
  assign addr_o = reg_addr;
  assign size_o = reg_size;
  assign data_o = reg_data;

  assign mem_rev_header_cast_o = mem_fwd_header_li;
  assign mem_rev_v_o = v_r;
  assign mem_fwd_yumi_li = mem_rev_ready_and_i & mem_rev_v_o;

  // SC returns whether it failed, in the addressed word
  wire [reg_data_width_p-1:0] sc_data_lo = reg_data_width_p'(sc_fail_lo) << (word_width_gp*word_sel_li);
  wire [reg_data_width_p-1:0] rev_data_lo = sc_v_lo ? sc_data_lo : rdata_lo;

  localparam sel_width_lp = `BSG_SAFE_CLOG2(reg_data_width_p>>3);
  localparam size_width_lp = `BSG_SAFE_CLOG2(sel_width_lp);
  bsg_bus_pack
   #(.in_width_p(reg_data_width_p), .out_width_p(bedrock_fill_width_p))
   fwd_bus_pack
    (.data_i(rev_data_lo)
     // Only select between words, sub-word reads come from the bottom of the word
     ,.sel_i({word_sel_li, word_offset_width_lp'(0)})
     ,.size_i(mem_rev_header_cast_o.size[0+:size_width_lp])
     ,.data_o(mem_rev_data_o)
     );

  // synopsys translate_off
  always_ff @(negedge clk_i)
    begin
      assert(reset_i !== '0 || ~mem_fwd_v_li | (v_r | ~wr_not_rd | (|w_v_o)) | (v_r | ~rd_not_wr | (|r_v_o)))
        else $error("Command to non-existent register: %x", addr_o);
    end
  // synopsys translate_on

endmodule

