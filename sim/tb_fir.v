`timescale 1ns/1ps
// Core test: impulse response must equal the coefficients, then random data
// is compared against a direct-form 31-tap behavioural model.
module tb_fir;
    reg clk = 0, rst = 1, in_valid = 0;
    reg signed [15:0] x_in = 0;
    wire out_valid; wire signed [15:0] y_out;
    fir_symmetric dut(.clk(clk),.rst(rst),.in_valid(in_valid),.x_in(x_in),
                      .out_valid(out_valid),.y_out(y_out));
    always #5 clk = ~clk;

    integer h [0:30];
    integer hist [0:30];
    integer exp_q [0:1023];
    integer n_in = 0, n_out = 0, errors = 0, i, j, seed = 1;
    reg signed [63:0] acc; integer r;

    initial begin
        h[0]=39;h[1]=43;h[2]=-38;h[3]=-179;h[4]=-222;h[5]=0;h[6]=428;h[7]=676;
        h[8]=292;h[9]=-734;h[10]=-1663;h[11]=-1328;h[12]=992;h[13]=4790;h[14]=8370;
        h[15]=9838;
        for (i=0;i<15;i=i+1) h[30-i]=h[i];
        for (i=0;i<31;i=i+1) hist[i]=0;
    end

    // checker
    always @(posedge clk) if (out_valid) begin
        if (y_out !== exp_q[n_out]) begin
            errors = errors + 1;
            $display("MISMATCH n=%0d dut=%0d exp=%0d", n_out, y_out, exp_q[n_out]);
        end
        n_out = n_out + 1;
    end

    task send(input integer v);
        begin
            @(negedge clk); x_in = v; in_valid = 1;
            for (j=30;j>0;j=j-1) hist[j]=hist[j-1];
            hist[0]=v; acc=0;
            for (j=0;j<31;j=j+1) acc = acc + h[j]*hist[j];
            r = (acc + 16384) >>> 15;
            if (r > 32767) r = 32767; if (r < -32768) r = -32768;
            exp_q[n_in] = r; n_in = n_in + 1;
            @(negedge clk); in_valid = 0;
            repeat (2) @(negedge clk);          // gap between samples
        end
    endtask

    initial begin
        repeat (4) @(negedge clk); rst = 0;
        send(32767);                            // impulse (~1.0)
        for (i=0;i<40;i=i+1) send(0);
        for (i=0;i<600;i=i+1) send($random(seed) % 20000);   // random
        for (i=0;i<80;i=i+1)  send(32767);      // step -> tests saturation / DC gain
        for (i=0;i<80;i=i+1)  send(-32768);
        repeat (20) @(negedge clk);
        $display("samples in=%0d out=%0d errors=%0d  %s", n_in, n_out, errors,
                 (errors==0 && n_in==n_out) ? "PASS" : "FAIL");
        $finish;
    end
endmodule
