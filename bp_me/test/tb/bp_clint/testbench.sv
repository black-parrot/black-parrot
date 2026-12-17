
`timescale 1ns/1ps

`include "bp_common_defines.svh"
`include "bp_me_defines.svh"

module tb_clint
  import bp_common_pkg::*;
  import bp_me_pkg::*;
  #(
    parameter bp_params_e bp_params_p = e_bp_default_cfg
    `declare_bp_proc_params(bp_params_p)
    `declare_bp_bedrock_if_widths(paddr_width_p, lce_id_width_p, cce_id_width_p, did_width_p, lce_assoc_p)
    , localparam cfg_bus_width_lp = `bp_cfg_bus_width(vaddr_width_p, hio_width_p, core_id_width_p, cce_id_width_p, lce_id_width_p, did_width_p)
   ) ();

  `declare_bp_bedrock_if(paddr_width_p, lce_id_width_p, cce_id_width_p, did_width_p, lce_assoc_p);

  // Clock generation
  logic clk_i = 1'b0;
  logic rt_clk_i = 1'b0;

  always #5 clk_i = ~clk_i;
  always #40 rt_clk_i = ~rt_clk_i;

  // CLINT interface signals
  logic reset_i;
  logic [cfg_bus_width_lp-1:0] cfg_bus_i;

  bp_bedrock_mem_fwd_header_s mem_fwd_header_i;
  logic [bedrock_fill_width_p-1:0] mem_fwd_data_i;
  logic mem_fwd_v_i, mem_fwd_ready_and_o;

  bp_bedrock_mem_rev_header_s mem_rev_header_o;
  logic [bedrock_fill_width_p-1:0] mem_rev_data_o;
  logic mem_rev_v_o, mem_rev_ready_and_i;

  logic debug_irq_o;
  logic software_irq_o;
  logic timer_irq_o;
  logic m_external_irq_o;
  logic s_external_irq_o;

  // Device under test
  bp_me_clint_slice #(.bp_params_p(bp_params_p)) dut
    (.clk_i(clk_i)
     ,.rt_clk_i(rt_clk_i)
     ,.reset_i(reset_i)
     ,.cfg_bus_i(cfg_bus_i)
     ,.mem_fwd_header_i(mem_fwd_header_i)
     ,.mem_fwd_data_i(mem_fwd_data_i)
     ,.mem_fwd_v_i(mem_fwd_v_i)
     ,.mem_fwd_ready_and_o(mem_fwd_ready_and_o)
     ,.mem_rev_header_o(mem_rev_header_o)
     ,.mem_rev_data_o(mem_rev_data_o)
     ,.mem_rev_v_o(mem_rev_v_o)
     ,.mem_rev_ready_and_i(mem_rev_ready_and_i)
     ,.debug_irq_o(debug_irq_o)
     ,.software_irq_o(software_irq_o)
     ,.timer_irq_o(timer_irq_o)
     ,.m_external_irq_o(m_external_irq_o)
     ,.s_external_irq_o(s_external_irq_o)
     );

  // Send a BedRock read and verify the returned data
  task automatic check_read(
    input logic [paddr_width_p-1:0] addr,
    input logic [2:0] access_size,
    input logic [63:0] expected
  );
    bp_bedrock_mem_fwd_header_s header;
    logic [63:0] mask;
    logic [63:0] actual;
    int count;

    begin
      header = '0;
      header.msg_type = e_bedrock_mem_rd;
      header.addr = addr;
      header.size = bp_bedrock_msg_size_e'(access_size);

      @(negedge clk_i);
      mem_fwd_header_i = header;
      mem_fwd_v_i = 1'b1;

      // Wait for request acceptance
      count = 0;
      do begin
        @(posedge clk_i);
        count++;
        if (count > 20)
          $fatal(1, "Request timeout at %h", addr);
      end while (!mem_fwd_ready_and_o);

      @(negedge clk_i);
      mem_fwd_v_i = 1'b0;

      // Wait for response
      count = 0;
      while (!mem_rev_v_o) begin
        @(negedge clk_i);
        count++;
        if (count > 20)
          $fatal(1, "Response timeout at %h", addr);
      end

      actual = mem_rev_data_o[63:0];

      // Compare only the bytes requested
      mask = access_size == 3
             ? '1
             : ((64'h1 << (8 << access_size)) - 1);

      if ((actual & mask) !== (expected & mask))
        $fatal(1,
          "FAIL addr=%h size=%0d got=%h expected=%h",
          addr, access_size, actual & mask, expected & mask);

      $display("PASS addr=%h size=%0d data=%h",
               addr, access_size, actual & mask);

      // Accept response after checking
      mem_rev_ready_and_i = 1'b1;
      @(posedge clk_i);
      @(negedge clk_i);
      mem_rev_ready_and_i = 1'b0;
    end
  endtask

  initial begin
    reset_i = 1'b1;
    cfg_bus_i = '0;
    mem_fwd_header_i = '0;
    mem_fwd_data_i = '0;
    mem_fwd_v_i = 1'b0;
    mem_rev_ready_and_i = 1'b0;

    repeat (6) @(negedge clk_i);
    reset_i = 1'b0;

    // Force timer to a known value with nonzero upper 32 bits
    force dut.mtime_r = 64'h1234_5678_abcd_ef12;

    repeat (3) @(negedge clk_i);

    // 64-bit read
    check_read('h30_bff8, 3, 64'h1234_5678_abcd_ef12);

    // Lower 32 bits
    check_read('h30_bff8, 2, 64'h0000_0000_abcd_ef12);

    // Upper 32 bits: main regression test
    check_read('h30_bffc, 2, 64'h0000_0000_1234_5678);

    // 16-bit reads
    check_read('h30_bffa, 1, 64'h0000_0000_0000_abcd);
    check_read('h30_bffe, 1, 64'h0000_0000_0000_1234);

    // 8-bit read
    check_read('h30_bfff, 0, 64'h0000_0000_0000_0012);

    $display("[BSG-PASS] CLINT mtime read-access regression");
    $finish;
  end

endmodule
