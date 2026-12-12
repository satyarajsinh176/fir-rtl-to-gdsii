// -----------------------------------------------------------------------------
// seg7_msg.v : fixed status messages on the Nexys A7 8-digit 7-segment display
//   msg_sel 0 : "FIrO"  (FIR filter enabled)
//   msg_sel 1 : "rUn"   (FPGA processing samples)
//   msg_sel 2 : "PrOC"  (Signal processing active)
//   msg_sel 3 : "PASS"  (Filter verification successful)
//   msg_sel 4 : "FAIL"  (verification reported mismatches)
// Segments and digit enables are ACTIVE LOW on the Nexys A7.
// Digit AN[7] is the leftmost digit, AN[0] the rightmost.
// -----------------------------------------------------------------------------
module seg7_msg #(
    parameter SCAN_BITS = 14        // digit changes every 2^14 clocks -> ~760 Hz refresh @100 MHz
)(
    input  wire       clk,
    input  wire       rst,
    input  wire [2:0] msg_sel,
    output reg  [6:0] seg_n,        // {g,f,e,d,c,b,a}, 0 = lit
    output wire       dp_n,
    output reg  [7:0] an_n          // 0 = digit on
);
    // segment patterns, 1 = lit, bit0 = a ... bit6 = g
    localparam [6:0] BL = 7'h00,  // blank
                     F  = 7'h71,  // F
                     I  = 7'h30,  // I
                     R  = 7'h50,  // r
                     O  = 7'h3F,  // O
                     U  = 7'h3E,  // U
                     N  = 7'h54,  // n
                     P  = 7'h73,  // P
                     C  = 7'h39,  // C
                     A  = 7'h77,  // A
                     S  = 7'h6D,  // S
                     L  = 7'h38;  // L

    reg [SCAN_BITS+2:0] cnt;
    wire [2:0] d = cnt[SCAN_BITS+2:SCAN_BITS];     // digit being driven
    always @(posedge clk) begin
        if (rst) cnt <= 0;
        else     cnt <= cnt + 1'b1;
    end

    reg [6:0] ch;
    always @* begin
        ch = BL;
        case (msg_sel)
            3'd0: case (d) 3'd5: ch = F; 3'd4: ch = I; 3'd3: ch = R; 3'd2: ch = O; default: ch = BL; endcase
            3'd1: case (d) 3'd4: ch = R; 3'd3: ch = U; 3'd2: ch = N;                default: ch = BL; endcase
            3'd2: case (d) 3'd5: ch = P; 3'd4: ch = R; 3'd3: ch = O; 3'd2: ch = C; default: ch = BL; endcase
            3'd3: case (d) 3'd5: ch = P; 3'd4: ch = A; 3'd3: ch = S; 3'd2: ch = S; default: ch = BL; endcase
            3'd4: case (d) 3'd5: ch = F; 3'd4: ch = A; 3'd3: ch = I; 3'd2: ch = L; default: ch = BL; endcase
            default: ch = BL;
        endcase
    end

    always @(posedge clk) begin
        seg_n <= ~ch;
        an_n  <= ~(8'b0000_0001 << d);
    end
    assign dp_n = 1'b1;              // decimal point off
endmodule