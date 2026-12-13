/* verilator lint_off BLKSEQ */
/* verilator lint_off SYNCASYNCNET */
`timescale 1ns/1ps
`default_nettype none

module TbFirParallel #(
    parameter int Lanes = 3,
    parameter bit DspFirst = 1'b0
);
    localparam int Latency = 12;
    logic TapsValid = 0, TapsReady;
    logic [6:0] TapsData = 81, ActiveTaps;
    logic Clk = 0, ResetN = 0;
    logic SValid = 0, SReady, MValid, MReady = 1;
    logic [16*Lanes-1:0] SData = 0, MData;
    logic SPreview = 0;
    logic [Lanes-1:0] SKeep = '1, MKeep;
    logic [Lanes-1:0] MSaturated;
    logic [31:0] MEpoch;
    logic CoeffValid = 0, CoeffReady;
    logic [5:0] CoeffIndex = 0;
    logic signed [15:0] CoeffData = 0;
    logic CommitValid = 0, CommitReady, CommitDone;
    logic ShiftValid = 0, ShiftReady;
    logic [4:0] ShiftData = 15;
    logic StateClearValid = 0, StateClearReady;
    logic Busy, ActiveBank, CommitPending, ConfigError, ClearStatus = 0;
    logic [31:0] CoeffEpoch;
    logic ForceStall = 0, RandomStall = 0, Continuous = 0;
    int Tick = 0, Accepted = 0, Produced = 0, Checked = 0;
    int ContinuousBlocks = 0, ContinuousFirst = 0, ContinuousLast = 0;
    int RefShift = 15, RefTaps = 81;
    logic signed [15:0] RefCoeff [0:81] = '{default:0};
    logic signed [15:0] NextCoeff [0:40];
    logic signed [15:0] RefHistory [0:80] = '{default:0};
    typedef struct packed {
        logic [16*Lanes-1:0] Data;
        logic [Lanes-1:0] Saturated;
        logic [31:0] Epoch;
        int Cycle;
        bit Steady;
    } ExpectedT;
    ExpectedT Queue [$];
    bit Held = 0;
    logic [16*Lanes-1:0] HeldData;
    logic [Lanes-1:0] HeldSaturated;
    logic [31:0] HeldEpoch;
    FirParallel #(.Lanes(Lanes), .DspFirst(DspFirst)) Dut (.*);
    initial begin wait (ResetN); @(negedge Clk); assert (ActiveTaps == 81 && TapsReady) else $fatal(1,"default FIR length"); end
    always #5 Clk = ~Clk;
    always @(negedge Clk) MReady = !ForceStall && (!RandomStall || $urandom_range(0,3) != 0);

    function automatic logic [16:0] Golden(input longint signed Sum);
        longint signed Value;
        bit Sat;
        Value = RefShift == 0 ? Sum : Sum < 0 ? -((-Sum+(64'sd1 << (RefShift-1))) >>> RefShift) :
                                                (Sum+(64'sd1 << (RefShift-1))) >>> RefShift;
        Sat = Value > 32767 || Value < -32768;
        if (Value > 32767) Value = 32767;
        if (Value < -32768) Value = -32768;
        return {Sat,16'(Value)};
    endfunction

    always @(posedge Clk) begin : Observe
        ExpectedT Expected, NewExpected;
        longint signed Sum;
        logic signed [15:0] Sample;
        Tick++;
        if (!ResetN) begin
            Queue.delete(); Held = 0;
            for (int Index = 0; Index < 81; Index++) RefHistory[Index] = 0;
        end else begin
            if (Held) assert (MValid && {MData,MSaturated,MEpoch} == {HeldData,HeldSaturated,HeldEpoch})
                else $fatal(1,"output changed under backpressure");
            Held = MValid && !MReady;
            HeldData = MData; HeldSaturated = MSaturated; HeldEpoch = MEpoch;
            if (MValid && MReady) begin
                assert (Queue.size() > 0) else $fatal(1,"unexpected output");
                Expected = Queue.pop_front();
                assert (MKeep == '1 && {MData,MSaturated,MEpoch} === {Expected.Data,Expected.Saturated,Expected.Epoch})
                    else $fatal(1,"parallel=%0d sample=%0d data=%h expected=%h sat=%h expected_sat=%h epoch=%d expected_epoch=%d",Lanes,Produced,MData,Expected.Data,MSaturated,Expected.Saturated,MEpoch,Expected.Epoch);
                Produced += Lanes; Checked += Lanes;
                if (Expected.Steady) begin
                    assert (Tick-Expected.Cycle == Latency) else $fatal(1,"latency got=%0d expected=%0d",Tick-Expected.Cycle,Latency);
                    if (ContinuousBlocks == 0) ContinuousFirst = Tick;
                    ContinuousLast = Tick; ContinuousBlocks++;
                end
            end
            if (SValid && SReady) begin
                NewExpected = '0;
                for (int Lane = 0; Lane < Lanes; Lane++) begin
                    Sample = SData[16*Lane +: 16];
                    Sum = 64'(Sample)*64'(RefCoeff[0]);
                    for (int Tap = 1; Tap < RefTaps; Tap++) Sum += 64'(RefHistory[Tap-1])*64'(RefCoeff[Tap]);
                    {NewExpected.Saturated[Lane],NewExpected.Data[16*Lane +: 16]} = Golden(Sum);
                    for (int Tap = 80; Tap > 0; Tap--) RefHistory[Tap] = RefHistory[Tap-1];
                    RefHistory[0] = Sample;
                end
                NewExpected.Epoch = CoeffEpoch; NewExpected.Cycle = Tick; NewExpected.Steady = Continuous;
                Queue.push_back(NewExpected); Accepted += Lanes;
            end
        end
    end

    task automatic Drain;
        int Count;
        Count = 0;
        do begin @(negedge Clk); Count++; if (Count > 300) $fatal(1,"drain timeout"); end while (Busy);
        assert (Queue.size() == 0) else $fatal(1,"lost output");
    endtask
    task automatic WriteCoefficients(input int Mode);
        for (int Index = 0; Index < 41; Index++) begin
            @(negedge Clk);
            NextCoeff[Index] = Mode == 0 ? 16'($urandom) : Mode == 1 ? 16'sh8000 :
                               Mode == 2 ? (Index[0] ? 16'sh8000 : 16'sh7fff) :
                               Index == 40 ? 16'sh7fff : 16'sd0;
            CoeffValid = 1; CoeffIndex = 6'(Index); CoeffData = NextCoeff[Index];
            @(posedge Clk); assert (CoeffReady) else $fatal(1,"coefficient not ready");
        end
        @(negedge Clk); CoeffValid = 0;
    endtask
    task automatic Commit;
        logic BankBefore;
        logic [31:0] EpochBefore;
        BankBefore = ActiveBank; EpochBefore = CoeffEpoch;
        @(negedge Clk); CommitValid = 1;
        @(posedge Clk); assert (CommitReady) else $fatal(1,"commit not ready");
        @(negedge Clk); CommitValid = 0;
        wait (CommitDone);
        @(negedge Clk);
        assert (ActiveBank == !BankBefore && CoeffEpoch == EpochBefore+1) else $fatal(1,"commit version mismatch");
        for (int Index = 0; Index < 82; Index++) RefCoeff[Index] = Index < RefTaps ? NextCoeff[Index <= (RefTaps-1)/2 ? Index : RefTaps-1-Index] : 0;
        Drain();
    endtask
    task automatic SetShift(input int Value);
        Drain();
        @(negedge Clk); ShiftValid = 1; ShiftData = 5'(Value); RefShift = Value;
        @(posedge Clk); assert (ShiftReady) else $fatal(1,"shift not ready");
        @(negedge Clk); ShiftValid = 0;
    endtask
    task automatic ClearHistory;
        Drain();
        @(negedge Clk); StateClearValid = 1;
        @(posedge Clk); assert (StateClearReady) else $fatal(1,"clear not ready");
        @(negedge Clk); StateClearValid = 0;
        for (int Index = 0; Index < 81; Index++) RefHistory[Index] = 0;
    endtask
    task automatic Stream(input int Blocks, input int Mode, input bit Gaps);
        for (int Block = 0; Block < Blocks; Block++) begin
            @(negedge Clk);
            SValid = 1;
            for (int Lane = 0; Lane < Lanes; Lane++)
                SData[16*Lane +: 16] = Mode == 0 ? 16'($urandom) : Mode == 1 ? 16'sh8000 :
                                      Mode == 2 ? ((Block+Lane)%2 == 0 ? 16'sh7fff : 16'sh8000) :
                                      Block == 0 && Lane == 0 ? 16'sh7fff : 16'sd0;
            do @(posedge Clk); while (!SReady);
            if (Gaps && $urandom_range(0,3) == 0) begin
                @(negedge Clk); SValid = 0;
                repeat ($urandom_range(1,4)) @(negedge Clk);
            end
        end
        @(negedge Clk); SValid = 0;
    endtask

    initial begin
        repeat (4) @(negedge Clk); ResetN = 1;
        WriteCoefficients(0); Commit(); ClearHistory();
        Continuous = 1; Stream(256,0,0); Continuous = 0; Drain();
        assert (ContinuousBlocks == 256 && ContinuousLast-ContinuousFirst+1 == 256)
            else $fatal(1,"not continuous output");
        $display("PERF_PARALLEL_CORE lanes=%0d samples=%0d cycles=%0d latency=%0d",Lanes,Lanes*ContinuousBlocks,ContinuousLast-ContinuousFirst+1,Latency);
        RandomStall = 1;
        Stream(600,0,1); Drain();
        // 换系数保留全部历史；补偿项必须按新系数重算。
        for (int Run = 0; Run < 6; Run++) begin
            WriteCoefficients(Run%4); Commit();
            Stream(160,Run%4,1); Drain();
        end
        for (int Shift = 0; Shift < 32; Shift++) begin
            SetShift(Shift); Stream(40,Shift%3,1); Drain();
        end
        SetShift(15); ClearHistory(); Stream(80,3,1); Drain();
        // 输出被阻塞时请求提交，旧结果不能混入新系数版本。
        WriteCoefficients(0); ForceStall = 1;
        Stream(4,0,0); repeat (20) @(negedge Clk);
        CommitValid = 1; @(posedge Clk); assert (CommitReady) else $fatal;
        @(negedge Clk); CommitValid = 0;
        repeat (10) @(negedge Clk);
        assert (CommitPending && !CommitDone) else $fatal(1,"commit did not wait for held output");
        ForceStall = 0; wait (CommitDone); @(negedge Clk);
        for (int Index = 0; Index < 82; Index++) RefCoeff[Index] = Index < RefTaps ? NextCoeff[Index <= (RefTaps-1)/2 ? Index : RefTaps-1-Index] : 0;
        Stream(100,0,1); Drain();
        @(negedge Clk); CoeffValid = 1; CoeffIndex = 63; CoeffData = 1;
        @(negedge Clk); CoeffValid = 0;
        assert (ConfigError) else $fatal(1,"bad coefficient index accepted");
        ClearStatus = 1; @(negedge Clk); ClearStatus = 0;
        assert (!ConfigError) else $fatal(1,"status did not clear");
        // Every supported length uses h[0] as the current sample: short filters have no leading zero delay.
        RandomStall = 1;
        for (int Length = 1; Length <= 82; Length++) begin
            Drain();
            @(negedge Clk); TapsValid = 1; TapsData = 7'(Length);
            @(posedge Clk); assert (TapsReady) else $fatal(1,"length configuration blocked");
            @(negedge Clk); TapsValid = 0; RefTaps = Length;
            WriteCoefficients(0); Commit();
            for (int Index = 0; Index < 81; Index++) RefHistory[Index] = 0;
            assert (ActiveTaps == 7'(Length)) else $fatal(1,"length commit mismatch");
            Stream(40,3,1); Stream(40,0,1); Drain();
        end
        @(negedge Clk); TapsValid = 1; TapsData = 83;
        @(negedge Clk); TapsValid = 0;
        assert (ConfigError && ActiveTaps == 82) else $fatal(1,"invalid length accepted");
        ClearStatus = 1; @(negedge Clk); ClearStatus = 0;
        $display("FIR_ORDER PASS lengths=1..82 max_order=81 impulse/random/stall/commit");
        RandomStall = 0; ContinuousBlocks = 0; Continuous = 1;
        Stream(256,0,0); Continuous = 0; Drain();
        assert (ContinuousBlocks == 256 && ContinuousLast-ContinuousFirst+1 == 256)
            else $fatal(1,"82-tap continuous output");
        $display("PERF_ORDER_CORE taps=82 order=81 lanes=%0d samples=%0d cycles=256 latency=12",Lanes,256*Lanes);
        ForceStall = 1; Stream(3,0,0);
        @(negedge Clk); ResetN = 0;
        repeat (3) @(negedge Clk);
        for (int Index = 0; Index < 82; Index++) RefCoeff[Index] = 0;
        RefShift = 15; RefTaps = 81; ForceStall = 0; ResetN = 1;
        WriteCoefficients(0); Commit(); Stream(120,0,1); Drain();
        $display("PARALLEL_FIR PASS lanes=%0d checked=%0d random/extreme/shift/commit/history/stall/reset",Lanes,Checked);
        $finish;
    end
    initial begin #2000000; $fatal(1,"parallel test timeout"); end
endmodule
`default_nettype wire
