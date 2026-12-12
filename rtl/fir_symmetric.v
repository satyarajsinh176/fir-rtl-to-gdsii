// -----------------------------------------------------------------------------
// fir_symmetric.v : 31-tap low-pass FIR, folded (symmetric) architecture
//   * Coefficients Q1.15 (16-bit signed), data 16-bit signed (Q1.15)
//   * h[k] == h[30-k]  ->  y[n] = sum_{k=0..14} h[k]*(x[n-k]+x[n-30+k]) + h[15]*x[n-15]
//   * 15 pre-adders + 16 multipliers (instead of 31), one sample per in_valid
//   * Fully pipelined, 7-cycle latency from in_valid to out_valid
//   * Output = round(acc / 2^15), saturated to 16 bits
// -----------------------------------------------------------------------------
module fir_symmetric (
    input  wire               clk,
    input  wire               rst,        // synchronous, active high
    input  wire               in_valid,   // 1-cycle strobe: x_in is a new sample
    input  wire signed [15:0] x_in,
    output wire               out_valid,  // 1-cycle strobe: y_out is valid
    output reg  signed [15:0] y_out
);
    localparam N   = 31;
    localparam H   = 15;      // index of centre tap
    localparam ACC = 34;      // worst case |sum| < 2^15 * 49426 < 2^31, 34b is safe

    // ---- Coefficient ROM (Q1.15), only first half + centre needed ----------
    function signed [15:0] coef;
        input integer k;
        begin
            case (k)
                0:  coef =     16'sd39;
                1:  coef =     16'sd43;
                2:  coef =    -16'sd38;
                3:  coef =   -16'sd179;
                4:  coef =   -16'sd222;
                5:  coef =      16'sd0;
                6:  coef =    16'sd428;
                7:  coef =    16'sd676;
                8:  coef =    16'sd292;
                9:  coef =   -16'sd734;
                10: coef =  -16'sd1663;
                11: coef =  -16'sd1328;
                12: coef =    16'sd992;
                13: coef =   16'sd4790;
                14: coef =   16'sd8370;
                default: coef = 16'sd9838;   // 15 : centre tap
            endcase
        end
    endfunction

    // ---- Stage 0 : delay line (shifts only when a new sample arrives) -------
    reg signed [15:0] dl [0:N-1];
    integer i;
    always @(posedge clk) begin
        if (rst) begin
            for (i = 0; i < N; i = i + 1) dl[i] <= 16'sd0;
        end else if (in_valid) begin
            dl[0] <= x_in;
            for (i = 1; i < N; i = i + 1) dl[i] <= dl[i-1];
        end
    end

    // ---- Valid pipeline ------------------------------------------------------
    reg [7:0] vp;
    always @(posedge clk) begin
        if (rst) vp <= 8'd0;
        else     vp <= {vp[6:0], in_valid};
    end
    assign out_valid = vp[7];

    // ---- Stage 1 : pre-adders (fold the symmetric pairs) ---------------------
    reg signed [16:0] pa [0:H];
    integer k;
    always @(posedge clk) begin
        for (k = 0; k < H; k = k + 1)
            pa[k] <= dl[k] + dl[N-1-k];
        pa[H] <= dl[H];                       // centre tap is not paired
    end

    // ---- Stage 2 : 16 multipliers (17b x 16b -> 33b) -> DSP48 ----------------
    reg signed [32:0] prod [0:H];
    always @(posedge clk)
        for (k = 0; k <= H; k = k + 1)
            prod[k] <= pa[k] * coef(k);

    // ---- Stages 3..6 : pipelined adder tree 16 -> 8 -> 4 -> 2 -> 1 -----------
    reg signed [ACC-1:0] s1 [0:7];
    reg signed [ACC-1:0] s2 [0:3];
    reg signed [ACC-1:0] s3 [0:1];
    reg signed [ACC-1:0] acc;
    always @(posedge clk) begin
        for (k = 0; k < 8; k = k + 1) s1[k] <= prod[2*k] + prod[2*k+1];
        for (k = 0; k < 4; k = k + 1) s2[k] <= s1[2*k]   + s1[2*k+1];
        s3[0] <= s2[0] + s2[1];
        s3[1] <= s2[2] + s2[3];
        acc   <= s3[0] + s3[1];
    end

    // ---- Stage 7 : round (add 0.5 LSB) and saturate --------------------------
    wire signed [ACC-1:0] rnd = (acc + (34'sd1 <<< 14)) >>> 15;
    always @(posedge clk) begin
        if      (rnd >  34'sd32767)  y_out <=  16'sd32767;
        else if (rnd < -34'sd32768)  y_out <= -16'sd32768;
        else                         y_out <= rnd[15:0];
    end
endmodule
