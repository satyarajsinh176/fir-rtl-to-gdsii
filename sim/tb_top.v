`timescale 1ns/1ps
// End-to-end test of the UART bridge (fast baud for simulation).
module tb_top;
    localparam CPB = 20;               // clks per bit in simulation
    reg clk = 0, rstn = 0, rx_line = 1;
    wire tx_line; wire [1:0] led;
    fir_top #(.CLK_HZ(CPB*1000), .BAUD(1000)) dut(
        .CLK100MHZ(clk), .CPU_RESETN(rstn), .UART_TXD_IN(rx_line),
        .UART_RXD_OUT(tx_line), .LED(led));
    always #5 clk = ~clk;

    task send_byte(input [7:0] b); integer k; begin
        rx_line = 0; repeat (CPB) @(posedge clk);
        for (k=0;k<8;k=k+1) begin rx_line = b[k]; repeat (CPB) @(posedge clk); end
        rx_line = 1; repeat (CPB) @(posedge clk);
    end endtask

    // receiver
    reg [7:0] rb; integer rk; reg [15:0] words [0:255]; integer nw = 0; reg [7:0] hi; reg have = 0;
    initial forever begin
        @(negedge tx_line);
        repeat (CPB + CPB/2) @(posedge clk);
        for (rk=0;rk<8;rk=rk+1) begin rb[rk] = tx_line; repeat (CPB) @(posedge clk); end
        if (!have) begin hi = rb; have = 1; end
        else begin words[nw] = {hi, rb}; nw = nw + 1; have = 0; end
    end

    integer i; reg signed [15:0] s;
    initial begin
        repeat (10) @(posedge clk); rstn = 1; repeat (10) @(posedge clk);
        send_byte(8'h7F); send_byte(8'hFF);                  // impulse 32767
        for (i=1;i<40;i=i+1) begin send_byte(8'h00); send_byte(8'h00); end
        repeat (CPB*40) @(posedge clk);
        $display("returned words: %0d (expect 40), overflow LED=%b", nw, led[1]);
        for (i=0;i<20;i=i+1) $write("%0d ", $signed(words[i]));
        $write("\n");
        $finish;
    end
endmodule
