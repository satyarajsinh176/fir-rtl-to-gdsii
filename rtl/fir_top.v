// -----------------------------------------------------------------------------
// fir_top.v : Nexys A7 top level  (PC --UART--> FIR --UART--> PC)
//   Protocol (8N1): every sample is 2 bytes, big-endian, 16-bit signed Q1.15.
//   For every sample received, one filtered sample (2 bytes) is returned.
// -----------------------------------------------------------------------------
module fir_top #(
    parameter CLK_HZ = 100_000_000,
    parameter BAUD   = 115_200
)(
    input  wire       CLK100MHZ,
    input  wire       CPU_RESETN,      // active-low push button
    input  wire       UART_TXD_IN,     // PC -> FPGA (FPGA receives)
    output wire       UART_RXD_OUT,    // FPGA -> PC (FPGA transmits)
    output wire [1:0] LED,
    output wire [6:0] SEG,           // 7-segment segments (active low)
    output wire       DP,
    output wire [7:0] AN             // 7-segment digit enables (active low)
);
    localparam CPB = CLK_HZ / BAUD;

    // reset synchroniser
    reg [2:0] rs = 3'b111;
    always @(posedge CLK100MHZ) rs <= {rs[1:0], ~CPU_RESETN};
    wire rst = rs[2];

    // ---------------- UART RX + byte-pair assembly ----------------
    wire [7:0] rx_byte;
    wire       rx_valid;
    uart_rx #(.CLKS_PER_BIT(CPB)) u_rx (
        .clk(CLK100MHZ), .rst(rst), .rx(UART_TXD_IN), .data(rx_byte), .valid(rx_valid));

    reg [7:0]        hi_byte;
    reg              have_hi;
    reg              s_valid;
    reg signed [15:0] s_data;
    reg              cmd_pass, cmd_fail;           // verdict commands from the PC
    always @(posedge CLK100MHZ) begin
        s_valid  <= 1'b0;
        cmd_pass <= 1'b0;
        cmd_fail <= 1'b0;
        if (rst) have_hi <= 1'b0;
        else if (rx_valid) begin
            if (!have_hi) begin hi_byte <= rx_byte; have_hi <= 1'b1; end
            else begin
                have_hi <= 1'b0;
                // Reserved frames: 0x8000 = "verification PASS", 0x8001 = "verification FAIL".
                // They are commands, not samples, so they are not sent to the filter.
                if      ({hi_byte, rx_byte} == 16'h8000) cmd_pass <= 1'b1;
                else if ({hi_byte, rx_byte} == 16'h8001) cmd_fail <= 1'b1;
                else begin
                    s_data  <= {hi_byte, rx_byte};
                    s_valid <= 1'b1;
                end
            end
        end
    end

    // ---------------- FIR core ----------------
    wire               y_valid;
    wire signed [15:0] y_data;
    fir_symmetric u_fir (
        .clk(CLK100MHZ), .rst(rst),
        .in_valid(s_valid), .x_in(s_data),
        .out_valid(y_valid), .y_out(y_data));

    // ---------------- Output FIFO (16 x 16b) ----------------
    reg [15:0] mem [0:15];
    reg [4:0]  wp, rp;
    wire       empty = (wp == rp);
    wire       full  = ((wp - rp) == 5'd16);
    reg        overflow;
    always @(posedge CLK100MHZ) begin
        if (rst) begin wp <= 0; overflow <= 1'b0; end
        else if (y_valid) begin
            if (!full) begin mem[wp[3:0]] <= y_data; wp <= wp + 1'b1; end
            else overflow <= 1'b1;
        end
    end

    // ---------------- UART TX serialiser ----------------
    reg        tx_start;
    reg [7:0]  tx_data;
    wire       tx_ready;
    reg [7:0]  lo_byte;
    reg        st;                     // 0: idle/send hi, 1: send lo
    uart_tx #(.CLKS_PER_BIT(CPB)) u_tx (
        .clk(CLK100MHZ), .rst(rst), .start(tx_start), .data(tx_data),
        .tx(UART_RXD_OUT), .ready(tx_ready));

    always @(posedge CLK100MHZ) begin
        tx_start <= 1'b0;
        if (rst) begin rp <= 0; st <= 1'b0; end
        else if (!st) begin
            if (!empty && tx_ready) begin
                tx_data  <= mem[rp[3:0]][15:8];
                lo_byte  <= mem[rp[3:0]][7:0];
                rp       <= rp + 1'b1;
                tx_start <= 1'b1;
                st       <= 1'b1;
            end
        end else if (tx_ready) begin
            tx_data  <= lo_byte;
            tx_start <= 1'b1;
            st       <= 1'b0;
        end
    end

    // LED0 toggles on every filtered sample, LED1 = FIFO overflow (sticky)
    reg tog = 1'b0;
    always @(posedge CLK100MHZ) if (y_valid) tog <= ~tog;
    assign LED = {overflow, tog};

    // ---------------- 7-segment status display (no switches) ----------------
    // 0 FIrO : filter loaded, idle
    // 1 rUn  : samples are arriving and being filtered
    // 2 PrOC : delay line full (31 samples), signal processing active
    // 3 PASS : PC reported 0 mismatches      4 FAIL : PC reported mismatches
    // Each text is held for at least 2 s so that it can be read.
    localparam ACT_TIMEOUT = CLK_HZ / 2;             // idle after 0.5 s without samples
    localparam DWELL       = (CLK_HZ / 10) * 20;     // minimum 2 s per message
    reg [31:0] act_cnt = 32'd0;
    reg [5:0]  proc_cnt = 6'd0;                      // samples accepted in this burst (max 31)
    wire active = (act_cnt != 32'd0);
    reg [1:0]  verdict = 2'd0;                       // 0 none, 1 pass, 2 fail
    always @(posedge CLK100MHZ) begin
        if (rst) begin act_cnt <= 32'd0; proc_cnt <= 6'd0; verdict <= 2'd0; end
        else begin
            if (s_valid) begin
                act_cnt <= ACT_TIMEOUT;
                if (proc_cnt != 6'd31) proc_cnt <= proc_cnt + 1'b1;
                verdict <= 2'd0;                     // a new run clears the old verdict
            end else if (act_cnt != 32'd0) act_cnt <= act_cnt - 1'b1;
            else proc_cnt <= 6'd0;
            if (cmd_pass) verdict <= 2'd1;
            if (cmd_fail) verdict <= 2'd2;
        end
    end

    wire [2:0] target = (verdict == 2'd1) ? 3'd3 :
                        (verdict == 2'd2) ? 3'd4 :
                        active ? ((proc_cnt == 6'd31) ? 3'd2 : 3'd1) : 3'd0;
    reg [2:0]  cur = 3'd0;
    reg [31:0] dwell = 32'd0;
    always @(posedge CLK100MHZ) begin
        if (rst) begin cur <= 3'd0; dwell <= 32'd0; end
        else begin
            if (dwell != 32'd0) dwell <= dwell - 1'b1;
            if (target < cur) begin                  // go back (new run / idle): immediately
                cur <= target; dwell <= DWELL;
            end else if (target > cur && dwell == 32'd0) begin   // go forward one step at a time
                cur   <= (cur < 3'd2) ? cur + 1'b1 : target;
                dwell <= DWELL;
            end
        end
    end
    wire [2:0] msg_sel = cur;

    seg7_msg u_disp (.clk(CLK100MHZ), .rst(rst), .msg_sel(msg_sel),
                     .seg_n(SEG), .dp_n(DP), .an_n(AN));
endmodule