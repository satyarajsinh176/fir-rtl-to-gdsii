// 8N1 UART receiver. CLKS_PER_BIT = clk_freq / baud
module uart_rx #(parameter CLKS_PER_BIT = 868) (
    input  wire       clk,
    input  wire       rst,
    input  wire       rx,
    output reg  [7:0] data,
    output reg        valid          // 1-cycle pulse
);
    reg rx_m, rx_s;
    always @(posedge clk) begin rx_m <= rx; rx_s <= rx_m; end   // synchroniser

    localparam IDLE = 2'd0, START = 2'd1, DATA = 2'd2, STOP = 2'd3;
    reg [1:0]  st;
    reg [15:0] cnt;
    reg [2:0]  bit_i;
    reg [7:0]  sh;

    always @(posedge clk) begin
        valid <= 1'b0;
        if (rst) begin
            st <= IDLE; cnt <= 0; bit_i <= 0;
        end else case (st)
            IDLE:  if (!rx_s) begin st <= START; cnt <= 0; end
            START: if (cnt == (CLKS_PER_BIT-1)/2) begin      // middle of start bit
                       cnt <= 0;
                       st  <= rx_s ? IDLE : DATA;            // glitch check
                       bit_i <= 0;
                   end else cnt <= cnt + 1'b1;
            DATA:  if (cnt == CLKS_PER_BIT-1) begin
                       cnt <= 0;
                       sh  <= {rx_s, sh[7:1]};               // LSB first
                       if (bit_i == 3'd7) st <= STOP;
                       else bit_i <= bit_i + 1'b1;
                   end else cnt <= cnt + 1'b1;
            STOP:  if (cnt == CLKS_PER_BIT-1) begin
                       cnt <= 0; st <= IDLE;
                       if (rx_s) begin data <= sh; valid <= 1'b1; end
                   end else cnt <= cnt + 1'b1;
        endcase
    end
endmodule
