// SPDX-License-Identifier: GPL-3.0-or-later
// The machine's clock (T353 D3): 29.0 MHz from the host's cpu_clk (100 MHz, never changes): VCO 100 / 2 x 29 = 1450 MHz, CLKOUT0 / 50. The PLL is held in
// reset by cpu_rst (core guide, "A clock of the core's own"); the machine's reset is released from LOCKED through two flops of the new clock, and the
// reset it makes is high as long as that clock does not run (the flops start at 0 = not locked). `locked` is the PLL's own, for the status register.
`timescale 1ns / 1ps
module exelvision_pll (
    input  wire cpu_clk,
    input  wire cpu_rst,
    output wire clk,         // 29.0 MHz
    output wire locked,      // cpu_clk's view: two flops
    output wire rst          // clk's reset: high until LOCKED has crossed into clk
);
    wire clkfb, clk_u, lk;
    PLLE2_BASE #(
        .BANDWIDTH("OPTIMIZED"), .CLKFBOUT_MULT(29), .CLKFBOUT_PHASE(0.0), .CLKIN1_PERIOD(10.0), .DIVCLK_DIVIDE(2),
        .CLKOUT0_DIVIDE(50), .CLKOUT0_DUTY_CYCLE(0.5), .CLKOUT0_PHASE(0.0), .STARTUP_WAIT("FALSE")
    ) u_exl_plle2 (
        .CLKIN1(cpu_clk), .CLKFBIN(clkfb), .CLKFBOUT(clkfb), .CLKOUT0(clk_u), .CLKOUT1(), .CLKOUT2(), .CLKOUT3(), .CLKOUT4(), .CLKOUT5(),
        .LOCKED(lk), .PWRDWN(1'b0), .RST(cpu_rst)
    );
    BUFG bufg (.I(clk_u), .O(clk));
    (* ASYNC_REG = "TRUE" *) reg [1:0] m_s = 2'b00;
    always @(posedge clk) m_s <= {m_s[0], lk};
    assign rst = ~m_s[1];
    (* ASYNC_REG = "TRUE" *) reg [1:0] c_s = 2'b00;
    always @(posedge cpu_clk) c_s <= {c_s[0], lk};
    assign locked = c_s[1];
endmodule
