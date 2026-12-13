`timescale 1ns/1ps
`default_nettype none
module TbFirQuantize;
    logic               Clk = 0, ResetN = 0;
    logic               SValid = 0, SReady, MValid, MReady = 1;
    logic signed [42:0] SData = 0, MRaw;
    logic signed [15:0] MData;
    logic               MSaturated;
    longint signed ExpectedRaw [0:2047];
    longint signed ExpectedValue [0:2047];
    bit                 ExpectedSaturation [0:2047];
    int                 Head = 0, Tail = 0, Cycles = 0, Mode = 0;
    bit                 Hold = 0;
    logic signed [42:0] HeldRaw;
    logic signed [15:0] HeldData;
    logic               HeldSaturation;
    logic        [31:0] RandomState = 32'h4321_5678;
    FirQuantize Dut (.RawData(SData), .*);
    always #5 Clk = ~Clk;
    always @(negedge Clk) MReady = Mode == 0 || (Mode == 1 && Cycles % 9 < 5);
    always @(posedge Clk) begin
        Cycles++;
        if (!ResetN) begin Head = 0; Tail = 0; Hold = 0; end
        else begin
            if (Hold && (!MValid || MRaw !== HeldRaw || MData !== HeldData || MSaturated !== HeldSaturation))
                $fatal(1,"quantizer output changed during backpressure");
            Hold = MValid && !MReady; HeldRaw = MRaw; HeldData = MData; HeldSaturation = MSaturated;
            if (SValid && SReady) begin
                longint signed Absolute, Value;
                Absolute = SData < 0 ? -longint'(SData) : longint'(SData);
                Value = (Absolute + 16384) / 32768;
                if (SData < 0) Value = -Value;
                ExpectedSaturation[Tail] = Value < -32768 || Value > 32767;
                if (Value < -32768) Value = -32768;
                if (Value > 32767) Value = 32767;
                ExpectedValue[Tail] = Value; ExpectedRaw[Tail] = longint'(SData); Tail++;
            end
            if (MValid && MReady) begin
                if (Head == Tail || longint'(MData) != ExpectedValue[Head] ||
                    longint'(MRaw) !== ExpectedRaw[Head] || MSaturated !== ExpectedSaturation[Head])
                    $fatal(1,"quantizer mismatch raw=%0d got=%0d expected=%0d",MRaw,MData,ExpectedValue[Head]);
                Head++;
            end
        end
    end
    task automatic Send(input longint signed Value);
        if (Value < -(64'sd1 << 42) || Value > ((64'sd1 << 42)-1))
            $fatal(1,"quantizer stimulus outside signed 43-bit range");
        @(negedge Clk); SData = 43'(Value); SValid = 1;
        do @(posedge Clk); while (!SReady);
        @(negedge Clk); SValid = 0;
    endtask
    task automatic Drain;
        int                 Guard;
        for (Guard = 0; Guard < 1000; Guard++) begin
            @(negedge Clk); if (!MValid) break;
        end
        if (Guard == 1000 || Head != Tail) $fatal(1,"quantizer drain");
    endtask
    initial begin
        repeat (4) @(negedge Clk); ResetN = 1;
        Send(0); Send(1); Send(-1);
        Send(16383); Send(16384); Send(16385);
        Send(-16383); Send(-16384); Send(-16385);
        Send(32767*64'sd32768); Send(32767*64'sd32768+16383); Send(32767*64'sd32768+16384);
        Send(-32768*64'sd32768); Send(-32768*64'sd32768-16383); Send(-32768*64'sd32768-16384);
        Send((64'sd1<<42)-1); Send(-(64'sd1<<42)); Drain();
        Mode = 1;
        repeat (509) begin
            RandomState = {RandomState[30:0],RandomState[31]^RandomState[21]^RandomState[1]^RandomState[0]};
            Send(longint'($signed(RandomState)) * 64'sd19);
        end
        Drain();
        Mode = 2; Send(16384); repeat (7) @(negedge Clk);
        ResetN = 0; repeat (3) @(negedge Clk);
        ResetN = 1; Mode = 0;
        repeat (3) begin @(negedge Clk); if (MValid) $fatal(1,"quantizer reset leaked data"); end
        Send(-16384); Send(16384); Drain();
        $display("PASS FIR_QUANTIZE signs, half-way rounding, saturation, raw alignment, backpressure and reset");
        $finish;
    end
    initial begin repeat (20000) @(posedge Clk); $fatal(1,"quantizer timeout"); end
endmodule
`default_nettype wire
