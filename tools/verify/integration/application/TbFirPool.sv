`timescale 1ns/1ps
`default_nettype none
module TbFirPool;
    logic Clk = 0, ResetN = 0, Run = 0;
    logic [4:0] ChannelSegments [0:7];
    logic SValid = 0, SReady, SBank = 0;
    logic [2:0] SChannel = 0;
    logic signed [15:0] SampleData = 0, MData;
    logic MValid, MReady = 1, MBank, MSaturated;
    logic [2:0] MChannel;
    logic signed [42:0] MRaw;
    logic CoeffValid = 0, CoeffReady;
    logic [2:0] CoeffChannel = 0, CoeffSegment = 0;
    logic [5:0] CoeffIndex = 0;
    logic signed [15:0] CoeffData = 0;
    logic StateClearValid = 0, StateClearReady, ClearStatus = 0, ConfigError, Busy;
    logic [2:0] StateClearChannel = 0;
    logic [7:0] ConfiguredChannels;
    logic signed [15:0] History [0:7][0:81], Coeff [0:7][0:81];
    longint signed Expected [0:4095];
    int ExpectedChannel [0:4095], Times [0:4095];
    bit ExpectedBank [0:4095];
    int Head = 0, Tail = 0, Cycles = 0, ReadyMode = 0, PerfCount = 0, PerfStart = 0;
    bit Hold = 0, Perf = 0;
    logic signed [42:0] HeldRaw;
    logic signed [15:0] HeldData;
    logic [2:0] HeldChannel;
    bit HeldBank, HeldSat;
    logic [31:0] RandomState = 32'h3141_5926;
    always #5 Clk = ~Clk;
    FirPool Dut (.*);
    function automatic int Length(input int Segment);
        return Segment < 2 ? 10 : Segment == 2 ? 20 : Segment == 3 ? 40 : 2;
    endfunction
    function automatic int Offset(input int Channel, input int Segment);
        int Count;
        if (Channel < 0 || Channel > 7) $fatal(1,"reference channel out of range");
        Count = 0;
        for (int Part = 0; Part < Segment; Part++)
            if (ChannelSegments[Channel][Part]) Count += Length(Part);
        return Count;
    endfunction
    always @(negedge Clk) begin
        RandomState = {RandomState[30:0],RandomState[31]^RandomState[21]^RandomState[1]^RandomState[0]};
        MReady = ReadyMode == 0 || (ReadyMode == 1 && (RandomState[2] || RandomState[6]));
    end
    always @(posedge Clk) begin
        Cycles++;
        if (!ResetN) begin
            Head = 0; Tail = 0; Hold = 0;
            for (int Channel = 0; Channel < 8; Channel++)
                for (int Tap = 0; Tap < 82; Tap++) History[Channel][Tap] = 0;
        end else begin
            if (Hold && (!MValid || MRaw !== HeldRaw || MData !== HeldData ||
                         MChannel !== HeldChannel || MBank !== HeldBank || MSaturated !== HeldSat))
                $fatal(1,"pool blocked result/tag changed");
            Hold = MValid && !MReady; HeldRaw = MRaw; HeldData = MData;
            HeldChannel = MChannel; HeldBank = MBank; HeldSat = MSaturated;
            if (CoeffValid && CoeffReady && CoeffSegment < 5 && !(CoeffChannel[2] && CoeffSegment >= 3) &&
                int'(CoeffIndex) < Length(int'(CoeffSegment)))
                Coeff[CoeffChannel][Offset(int'(CoeffChannel),int'(CoeffSegment))+int'(CoeffIndex)] = CoeffData;
            if (StateClearValid && StateClearReady)
                for (int Tap = 0; Tap < 82; Tap++) History[StateClearChannel][Tap] = 0;
            if (SValid && SReady) begin
                longint signed Acc;
                int Count;
                Count = Offset(int'(SChannel),5);
                Acc = longint'(SampleData)*longint'(Coeff[SChannel][0]);
                for (int Tap = 1; Tap < Count; Tap++) Acc += longint'(History[SChannel][Tap-1])*longint'(Coeff[SChannel][Tap]);
                Expected[Tail] = Acc; ExpectedChannel[Tail] = int'(SChannel);
                ExpectedBank[Tail] = SBank; Times[Tail] = Cycles; Tail++;
                for (int Tap = 81; Tap > 0; Tap--) History[SChannel][Tap] = History[SChannel][Tap-1];
                History[SChannel][0] = SampleData;
            end
            if (MValid && MReady) begin
                longint signed Value;
                bit Sat;
                if (Head == Tail || MRaw !== 43'(Expected[Head]) || int'(MChannel) != ExpectedChannel[Head] || MBank !== ExpectedBank[Head])
                    $fatal(1,"pool sample=%0d channel=%0d raw=%0d expected=%0d",Head,MChannel,MRaw,Expected[Head]);
                Value = (Expected[Head] < 0 ? -Expected[Head] : Expected[Head]);
                Value = (Value+16384)/32768;
                if (Expected[Head] < 0) Value = -Value;
                Sat = Value < -32768 || Value > 32767;
                if (Value < -32768) Value = -32768;
                if (Value > 32767) Value = 32767;
                if (longint'(MData) != Value || MSaturated !== Sat) $fatal(1,"pool quantization/tag mismatch");
                if (Perf) begin
                    if (Cycles-Times[Head] > 40) $fatal(1,"pool prefetch latency budget");
                    if (PerfCount == 0) PerfStart = Cycles;
                    PerfCount++;
                    if (PerfCount == 256) begin
                        if (Cycles-PerfStart > 256*41) $fatal(1,"pool prefetch cycle budget");
                        $display("PERF_FIR_POOL samples=256 cycles=%0d max_latency=40", Cycles-PerfStart+1); Perf = 0;
                    end
                end
                Head++;
            end
        end
    end
    task automatic Write(input int Channel, input int Segment, input int Tap, input logic signed [15:0] Value);
        if (Channel < 0 || Channel > 7 || Segment < 0 || Segment > 7 || Tap < 0 || Tap > 63)
            $fatal(1,"coefficient command cannot be represented");
        @(negedge Clk); CoeffValid = 1; CoeffChannel = 3'(Channel); CoeffSegment = 3'(Segment);
        CoeffIndex = 6'(Tap); CoeffData = Value;
        do @(posedge Clk); while (!CoeffReady);
        @(negedge Clk); CoeffValid = 0;
    endtask
    task automatic Load;
        for (int Channel = 0; Channel < 8; Channel++)
            for (int Segment = 0; Segment < 5; Segment++)
                if (ChannelSegments[Channel][Segment])
                    for (int Tap = 0; Tap < Length(Segment); Tap++)
                        Write(Channel,Segment,Tap,16'(RandomState));
    endtask
    task automatic Clear(input int Channel);
        if (Channel < 0 || Channel > 7) $fatal(1,"clear channel out of range");
        @(negedge Clk); StateClearValid = 1; StateClearChannel = 3'(Channel);
        do @(posedge Clk); while (!StateClearReady);
        @(negedge Clk); StateClearValid = 0;
    endtask
    task automatic Send(input int Count, input bit Gaps);
        @(negedge Clk); SValid = 1;
        for (int Job = 0; Job < Count; Job++) begin
            SChannel = Gaps ? RandomState[5:3] : 3'(Job % 8);
            SBank = Job[0]; SampleData = Job % 3 == 0 ? 16'sh8000 : 16'(RandomState);
            if (Gaps && RandomState[2:0] == 0) begin SValid = 0; repeat (2) @(negedge Clk); SValid = 1; end
            do @(posedge Clk); while (!SReady);
            @(negedge Clk);
        end
        SValid = 0;
    endtask
    task automatic Drain;
        while (Busy) @(negedge Clk);
        if (Head != Tail) $fatal(1,"pool sample loss");
    endtask
    initial begin
        for (int Channel = 0; Channel < 8; Channel++) ChannelSegments[Channel] = Channel < 4 ? 5'b11111 : 5'b00111;
        repeat (4) @(negedge Clk); ResetN = 1;
        Write(4,3,0,123);
        if (!ConfigError) $fatal(1,"short channel accepted long segment");
        ClearStatus = 1; @(negedge Clk); ClearStatus = 0;
        Load(); if (ConfiguredChannels != 8'hff) $fatal(1,"pool incomplete configuration");
        Run = 1; Perf = 1; Send(256,0); Drain();
        // Consecutive samples of the same channel exercise local RAM
        // read-after-write, without waiting for the earlier FIR result.
        @(negedge Clk); SValid = 1; SChannel = 0;
        for (int Job = 0; Job < 96; Job++) begin
            SampleData = 16'(Job*1597); SBank = Job[0];
            do @(posedge Clk); while (!SReady);
            @(negedge Clk);
        end
        SValid = 0; Drain();
        ReadyMode = 1; Send(721,1); Drain();
        @(negedge Clk); Run = 0;
        ChannelSegments[1] = 5'b01100; ChannelSegments[2] = 5'b01101;
        ChannelSegments[3] = 5'b10000; ChannelSegments[5] = 5'b00100;
        ChannelSegments[6] = 5'b00001; ChannelSegments[7] = 5'b00101;
        for (int Channel = 0; Channel < 8; Channel++) Clear(Channel);
        Load(); Run = 1; Send(631,1); Drain();
        // A coefficient-only update preserves each channel's history.
        @(negedge Clk); Run = 0; Load(); Run = 1; Send(133,1); Drain();
        ReadyMode = 2; Send(1,0);
        while (!MValid) @(negedge Clk);
        Run = 0; CoeffValid = 1; StateClearValid = 1;
        repeat (5) begin @(negedge Clk); if (CoeffReady || StateClearReady) $fatal(1,"pool config while blocked"); end
        CoeffValid = 0; StateClearValid = 0; ReadyMode = 0; Drain();
        ReadyMode = 2; Run = 1; Send(1,0);
        while (!MValid) @(negedge Clk);
        ResetN = 0; Run = 0; repeat (3) @(negedge Clk); ResetN = 1; ReadyMode = 0;
        if (ConfiguredChannels != 0) $fatal(1,"pool reset leaked configuration");
        Load(); Run = 1; Send(97,1); Drain();
        $display("PASS FIR_POOL four long/four short, mixed masks, raw sums, tags, stalls and reset"); $finish;
    end
    initial begin repeat (120000) @(posedge Clk); $fatal(1,"pool timeout"); end
endmodule
`default_nettype wire
