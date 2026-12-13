`timescale 1ns/1ps
`default_nettype none
module TbFirScheduler;
    logic Clk = 0, ResetN = 0, Run = 0, SValid = 0, SReady;
    logic signed [15:0] Samples [0:7], Results [0:7];
    logic [31:0] SFrameId = 0, MFrameId;
    logic MValid, MReady = 1;
    logic [7:0] MChannels, MSaturated;
    logic ChannelValid = 0, ChannelReady, ChannelEnable = 0;
    logic [2:0] ChannelIndex = 0;
    logic [4:0] ChannelSegments = 0;
    logic CoeffValid = 0, CoeffReady;
    logic [2:0] CoeffChannel = 0, CoeffSegment = 0;
    logic [5:0] CoeffIndex = 0;
    logic signed [15:0] CoeffData = 0;
    logic StateClearValid = 0, StateClearReady, ClearStatus = 0, Configured, ConfigError, Busy;
    logic [2:0] StateClearChannel = 0;
    logic [4:0] Masks [0:7];
    logic [7:0] Enabled = 0;
    logic signed [15:0] History [0:7][0:81], Coeff [0:7][0:81];
    longint signed Expected [0:8191][0:7];
    logic [7:0] ExpectedSat [0:8191], ExpectedMask [0:8191];
    logic [31:0] ExpectedId [0:8191];
    int InputTime [0:8191], Head = 0, Tail = 0, Cycles = 0, ReadyMode = 0;
    int IssueTime [0:1][0:7], IssueCount = 0, IssueStart = 0, IssueLast = 0, FirstGroupCycles = 0, MaxGroupCycles = 0;
    bit Perf = 0, Deadline = 0, Hold = 0;
    logic signed [15:0] HeldData [0:7];
    logic [31:0] HeldId;
    logic [7:0] HeldMask, HeldSat;
    logic [31:0] RandomState = 32'h2718_2818;
    FirScheduler Dut (.*);
    always #5 Clk = ~Clk;
    function automatic int Length(input int Segment);
        return Segment < 2 ? 10 : Segment == 2 ? 20 : Segment == 3 ? 40 : 2;
    endfunction
    function automatic int Offset(input int Channel, input int Segment);
        int Count;
        if (Channel < 0 || Channel > 7) $fatal(1,"reference channel out of range");
        Count = 0;
        for (int Part = 0; Part < Segment; Part++) if (Masks[Channel][Part]) Count += Length(Part);
        return Count;
    endfunction
    always @(negedge Clk) begin
        RandomState = {RandomState[30:0],RandomState[31]^RandomState[21]^RandomState[1]^RandomState[0]};
        MReady = ReadyMode == 0 || (ReadyMode == 1 && (RandomState[0] || RandomState[6]));
    end
    always @(posedge Clk) begin
        Cycles++;
        if (!ResetN) begin
            Head = 0; Tail = 0; Hold = 0; Enabled = 0;
            for (int Channel = 0; Channel < 8; Channel++) begin
                Masks[Channel] = 0;
                for (int Tap = 0; Tap < 82; Tap++) History[Channel][Tap] = 0;
            end
        end else begin
            if (Hold) begin
                if (!MValid || MFrameId !== HeldId || MChannels !== HeldMask || MSaturated !== HeldSat)
                    $fatal(1,"scheduler blocked metadata changed");
                for (int Channel = 0; Channel < 8; Channel++)
                    if (Results[Channel] !== HeldData[Channel]) $fatal(1,"scheduler blocked data changed");
            end
            Hold = MValid && !MReady; HeldId = MFrameId; HeldMask = MChannels; HeldSat = MSaturated;
            for (int Channel = 0; Channel < 8; Channel++) HeldData[Channel] = Results[Channel];
            if ((Run || Busy) && (CoeffReady || ChannelReady || StateClearReady)) $fatal(1,"scheduler config while active");
            if (ChannelValid && ChannelReady && (!ChannelEnable || ChannelSegments != 0) &&
                !(ChannelIndex[2] && (|ChannelSegments[4:3]))) begin
                if (Masks[ChannelIndex] != ChannelSegments)
                    for (int Tap = 0; Tap < 82; Tap++) History[ChannelIndex][Tap] = 0;
                Masks[ChannelIndex] = ChannelSegments;
                Enabled[ChannelIndex] = ChannelEnable;
            end
            if (StateClearValid && StateClearReady)
                for (int Tap = 0; Tap < 82; Tap++) History[StateClearChannel][Tap] = 0;
            if (CoeffValid && CoeffReady && CoeffSegment < 5 && !(CoeffChannel[2] && CoeffSegment >= 3) &&
                int'(CoeffIndex) < Length(int'(CoeffSegment)))
                Coeff[CoeffChannel][Offset(int'(CoeffChannel),int'(CoeffSegment))+int'(CoeffIndex)] = CoeffData;
            if (SValid && SReady) begin
                ExpectedId[Tail] = SFrameId; ExpectedMask[Tail] = Enabled; ExpectedSat[Tail] = 0; InputTime[Tail] = Cycles;
                for (int Channel = 0; Channel < 8; Channel++) begin
                    longint signed Acc, Value;
                    int Count;
                    Acc = 0;
                    if (Enabled[Channel]) begin
                        Count = Offset(Channel,5);
                        Acc = longint'(Samples[Channel])*longint'(Coeff[Channel][0]);
                        for (int Tap = 1; Tap < Count; Tap++) Acc += longint'(History[Channel][Tap-1])*longint'(Coeff[Channel][Tap]);
                        for (int Tap = 81; Tap > 0; Tap--) History[Channel][Tap] = History[Channel][Tap-1];
                        History[Channel][0] = Samples[Channel];
                    end
                    Value = Acc < 0 ? -Acc : Acc;
                    Value = (Value+16384)/32768;
                    if (Acc < 0) Value = -Value;
                    ExpectedSat[Tail][Channel] = Value < -32768 || Value > 32767;
                    if (Value < -32768) Value = -32768;
                    if (Value > 32767) Value = 32767;
                    Expected[Tail][Channel] = Value;
                end
                Tail++;
            end
            if (Dut.IssueFire) begin
                IssueTime[Dut.IssueBank][Dut.IssueChannel] = Cycles;
                if (Perf) begin
                    if (IssueCount == 0) IssueStart = Cycles;
                    if (Cycles-IssueStart > 16*41) $fatal(1,"scheduler issue budget");
                    IssueLast = Cycles;
                    IssueCount++;
                end
            end
            if (Perf && Dut.ReturnFire && Cycles-IssueTime[Dut.ReturnBank][Dut.ReturnChannel] > 40)
                $fatal(1,"scheduler sample latency");
            if (MValid && MReady) begin
                if (Head == Tail || MFrameId !== ExpectedId[Head] || MChannels !== ExpectedMask[Head] || MSaturated !== ExpectedSat[Head])
                    $fatal(1,"scheduler group ordering/metadata mismatch");
                for (int Channel = 0; Channel < 8; Channel++)
                    if (longint'(Results[Channel]) != Expected[Head][Channel])
                        $fatal(1,"scheduler frame=%0d ch=%0d got=%0d expected=%0d",MFrameId,Channel,Results[Channel],Expected[Head][Channel]);
                if (Perf && Head == 0) FirstGroupCycles = Cycles-InputTime[Head];
                if (Deadline) begin
                    if (Cycles-InputTime[Head] >= 360) $fatal(1,"scheduler missed sampling interval");
                    if (Cycles-InputTime[Head] > MaxGroupCycles) MaxGroupCycles = Cycles-InputTime[Head];
                end
                Head++;
            end
        end
    end
    task automatic Configure(input int Channel, input bit Enable, input logic [4:0] Mask);
        if (Channel < 0 || Channel > 7) $fatal(1,"configuration channel out of range");
        @(negedge Clk); ChannelValid = 1; ChannelIndex = 3'(Channel); ChannelEnable = Enable; ChannelSegments = Mask;
        do @(posedge Clk); while (!ChannelReady);
        @(negedge Clk); ChannelValid = 0;
    endtask
    task automatic Load(input int Kind);
        for (int Channel = 0; Channel < 8; Channel++) begin
            for (int Segment = 0; Segment < 5; Segment++) begin
                if (Masks[Channel][Segment]) begin
                    for (int Tap = 0; Tap < Length(Segment); Tap++) begin
                        @(negedge Clk); CoeffValid = 1; CoeffChannel = 3'(Channel); CoeffSegment = 3'(Segment); CoeffIndex = 6'(Tap);
                        CoeffData = Kind == 0 ? 16'(int'(RandomState) % 1024) : 16'(RandomState);
                        @(posedge Clk); if (!CoeffReady) $fatal(1,"scheduler coefficient not ready");
                    end
                end
            end
        end
        @(negedge Clk); CoeffValid = 0;
    endtask
    task automatic Send(input int Count, input int Gap);
        @(negedge Clk); SValid = 1;
        for (int Frame = 0; Frame < Count; Frame++) begin
            SFrameId++;
            for (int Channel = 0; Channel < 8; Channel++)
                Samples[Channel] = Frame % 3 == 0 ? 16'sh8000 : 16'(int'(RandomState)+Channel*119);
            do @(posedge Clk); while (!SReady);
            @(negedge Clk);
            if (Gap != 0 && Frame != Count-1) begin SValid = 0; repeat (Gap-1) @(negedge Clk); SValid = 1; end
        end
        SValid = 0;
    endtask
    task automatic Drain;
        while (Busy) @(negedge Clk);
        if (Head != Tail) $fatal(1,"scheduler lost group");
    endtask
    initial begin
        repeat (4) @(negedge Clk); ResetN = 1;
        Configure(4,1,5'b11111);
        if (!ConfigError) $fatal(1,"scheduler allowed fifth long channel");
        ClearStatus = 1; @(negedge Clk); ClearStatus = 0;
        for (int Channel = 0; Channel < 8; Channel++) Configure(Channel,1,Channel < 4 ? 5'b11111 : 5'b00111);
        Run = 1; @(negedge Clk); if (SReady || Configured) $fatal(1,"scheduler ran before coefficient load"); Run = 0;
        Load(0); if (!Configured) $fatal(1,"scheduler not configured");
        Run = 1; Perf = 1; Send(2,0); Drain(); Perf = 0;
        if (IssueCount != 16 || FirstGroupCycles >= 360) $fatal(1,"scheduler performance record incomplete latency=%0d",FirstGroupCycles);
        $display("PERF_FIR_SCHEDULER frames=2 samples=16 issue_cycles=%0d first_frame_cycles=%0d sample_latency_max=40",IssueLast-IssueStart+1,FirstGroupCycles);
        Deadline = 1; Send(4096,360); Drain(); Deadline = 0;
        $display("PERF_FIR_DEADLINE frames=4096 interval_cycles=360 max_frame_cycles=%0d",MaxGroupCycles);
        ReadyMode = 1; Send(117,0); Drain();
        // Runtime combinations change only while stopped and automatically clear this channel.
        @(negedge Clk); Run = 0;
        Configure(0,1,5'b01100); Configure(1,1,5'b01101); Configure(2,1,5'b10000);
        Configure(4,1,5'b00100); Configure(5,1,5'b00001); Configure(6,1,5'b00101);
        Load(1); Run = 1; Send(101,0); Drain();
        @(negedge Clk); Run = 0; StateClearValid = 1; StateClearChannel = 3;
        @(negedge Clk); StateClearValid = 0;
        Load(0); Run = 1; Send(97,0); Drain();
        // Low-load operation skips disabled channels and preserves their histories.
        @(negedge Clk); Run = 0;
        for (int Channel = 0; Channel < 8; Channel++) Configure(Channel,Channel == 2,Masks[Channel]);
        Run = 1; Send(35,0); Drain();
        @(negedge Clk); Run = 0;
        for (int Channel = 0; Channel < 8; Channel++) Configure(Channel,1,Masks[Channel]);
        Run = 1; ReadyMode = 2; Send(2,0);
        // Stop admission while queued jobs are still running; they must finish.
        Run = 0;
        repeat (40) begin @(negedge Clk); if (SReady || ChannelReady || CoeffReady || StateClearReady || !Busy) $fatal(1,"stop discarded queued groups"); end
        ReadyMode = 0; Drain();
        // Reset with two blocked resident groups; reload before reuse.
        Run = 1; ReadyMode = 2; Send(2,0);
        repeat (4) @(negedge Clk); ResetN = 0; Run = 0;
        repeat (3) @(negedge Clk); ResetN = 1; ReadyMode = 0;
        if (Busy || Configured) $fatal(1,"scheduler reset leaked state");
        for (int Channel = 0; Channel < 8; Channel++) Configure(Channel,1,Channel < 4 ? 5'b11111 : 5'b00111);
        Load(0); Run = 1; Send(13,0); Drain();
        $display("PASS FIR_SCHEDULER interleaved channels, two groups, exact output, stop/config/reset and deadlines"); $finish;
    end
    initial begin repeat (2000000) @(posedge Clk); $fatal(1,"scheduler timeout"); end
endmodule
`default_nettype wire
