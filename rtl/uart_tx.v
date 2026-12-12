// 8N1 UART transmitter. 'ready' is low in the same cycle 'start' is high.
module uart_tx #(parameter CLKS_PER_BIT = 868) (
    input  wire       clk,
    input  wire       rst,
    input  wire       start,         // 1-cycle pulse, only honoured when ready
    input  wire [7:0] data,
    output reg        tx,
    output wire       ready
);
    reg        busy;
    reg [15:0] cnt;
    reg [3:0]  bit_i;
    reg [9:0]  sh;                   // {stop, data[7:0], start}
    assign ready = ~busy & ~start;

    always @(posedge clk) begin
        if (rst) begin
            busy <= 1'b0; tx <= 1'b1; cnt <= 0; bit_i <= 0;
        end else if (!busy) begin
            tx <= 1'b1;
            if (start) begin
                sh <= {1'b1, data, 1'b0};
                busy <= 1'b1; cnt <= 0; bit_i <= 0;
            end
        end else begin
            tx <= sh[0];
            if (cnt == CLKS_PER_BIT-1) begin
                cnt <= 0;
                sh  <= {1'b1, sh[9:1]};
                if (bit_i == 4'd9) busy <= 1'b0;
                else bit_i <= bit_i + 1'b1;
            end else cnt <= cnt + 1'b1;
        end
    end
endmodule
