/* verilator lint_off BLKSEQ */
/* verilator lint_off SYNCASYNCNET */
`timescale 1ns/1ps
`default_nettype none

module TbFirScalar;
    logic TapsValid = 0, TapsReady;
    logic [6:0] TapsData = 81, ActiveTaps;
    logic Clk = 0, ResetN = 0;
    logic SValid = 0, SReady, SLast = 0, MValid, MReady = 1;
    logic signed [15:0] SData = 0, MData;
    logic [31:0] MEpoch;
    logic CoeffValid = 0, CoeffReady;
    logic [5:0] CoeffIndex = 0;
    logic signed [15:0] CoeffData = 0;
    logic CommitValid = 0, CommitReady, CommitDone;
    logic ShiftValid = 0, ShiftReady;
    logic [4:0] ShiftData = 15;
    logic StateClearValid = 0, StateClearReady;
    logic Busy, ActiveBank, CommitPending, ConfigError, ClearStatus = 0;
    logic [31:0] CoeffEpoch, AcceptedCount, ProducedCount, ActiveCycles, OutputStallCycles, SaturationCount;
    logic RandomStall = 0, ForceStall = 0;
    logic signed [15:0] RefBank [0:1][0:40] = '{default:'{default:0}};
    logic signed [15:0] RefHistory [0:79] = '{default:0};
    logic [31:0] RefEpoch = 0;
    bit RefBankSelect = 0;
    int RefShift = 15, Accepted = 0, Produced = 0, Saturated = 0, Checked = 0;
    typedef struct packed { logic [15:0] Data; bit Saturated; logic [31:0] Epoch; } ExpectedT;
    ExpectedT Queue [$];
    bit Held = 0;
    logic [47:0] HeldOutput;
    FirScalar Dut (.*);
    initial begin wait (ResetN); @(negedge Clk); assert (ActiveTaps == 81 && TapsReady) else $fatal(1,"default FIR length"); end
    always #5 Clk = ~Clk;
    always @(negedge Clk) MReady = !ForceStall && (!RandomStall || $urandom_range(0,3) != 0);

    function automatic ExpectedT Golden(input logic signed [15:0] Sample);
        longint signed Sum, Rounded;
        ExpectedT Expected;
        Sum = 64'(Sample)*64'(RefBank[RefBankSelect][0]);
        for (int Tap = 1; Tap < 81; Tap++)
            Sum += 64'(RefHistory[Tap-1])*64'(RefBank[RefBankSelect][Tap <= 40 ? Tap : 80-Tap]);
        Rounded = RefShift == 0 ? Sum : Sum < 0 ? -((-Sum+(64'sd1 << (RefShift-1))) >>> RefShift) :
                                                  (Sum+(64'sd1 << (RefShift-1))) >>> RefShift;
        Expected.Saturated = Rounded > 32767 || Rounded < -32768;
        if (Rounded > 32767) Rounded = 32767;
        if (Rounded < -32768) Rounded = -32768;
        Expected.Data = 16'(Rounded); Expected.Epoch = RefEpoch;
        return Expected;
    endfunction
    always @(posedge Clk) begin : Observe
        ExpectedT Expected;
        if (!ResetN) begin
            Queue.delete(); Held = 0; Accepted = 0; Produced = 0; Saturated = 0;
            for (int Index = 0; Index < 80; Index++) RefHistory[Index] = 0;
        end else begin
            if (Held) assert (MValid && {MEpoch,MData} == HeldOutput) else $fatal(1,"held scalar output changed");
            Held = MValid && !MReady; HeldOutput = {MEpoch,MData};
            if (MValid && MReady) begin
                assert (Queue.size() != 0) else $fatal(1,"extra padded output");
                Expected = Queue.pop_front();
                assert ({MEpoch,MData} == {Expected.Epoch,Expected.Data})
                    else $fatal(1,"scalar mismatch sample=%0d got=%0d expected=%0d epoch=%0d expected_epoch=%0d",Produced,MData,$signed(Expected.Data),MEpoch,Expected.Epoch);
                Produced++; Checked++; Saturated += int'(Expected.Saturated);
            end
            if (SValid && SReady) begin
                Queue.push_back(Golden(SData)); Accepted++;
                for (int Index = 79; Index > 0; Index--) RefHistory[Index] = RefHistory[Index-1];
                RefHistory[0] = SData;
            end
        end
    end
    task automatic Drain;
        int Count;
        Count = 0;
        do begin @(negedge Clk); Count++; if (Count > 500) $fatal(1,"scalar drain timeout queued=%0d",Queue.size()); end while (Busy);
        assert (Queue.size() == 0) else $fatal(1,"tail did not produce all real outputs");
        repeat (3) @(negedge Clk);
        assert (AcceptedCount == 32'(Accepted) && ProducedCount == 32'(Produced) &&
                SaturationCount == 32'(Saturated)) else $fatal(1,"scalar counters count padded or skipped samples");
        assert (ActiveCycles > 0) else $fatal(1,"activity counter inactive");
    endtask
    task automatic Coefficients(input bit Partial);
        for (int Index = 0; Index < 41; Index++) begin
            if (Partial && Index != 0 && Index != 40) continue;
            @(negedge Clk); CoeffValid = 1; CoeffIndex = 6'(Index); CoeffData = 16'($urandom);
            RefBank[!RefBankSelect][Index] = CoeffData;
            @(posedge Clk); assert (CoeffReady) else $fatal(1,"coefficient write blocked");
        end
        @(negedge Clk); CoeffValid = 0;
    endtask
    task automatic Commit;
        @(negedge Clk); CommitValid = 1;
        @(posedge Clk); assert (CommitReady) else $fatal(1,"partial-prefix commit not ready");
        @(negedge Clk); CommitValid = 0;
        wait (CommitDone); @(negedge Clk);
        RefBankSelect = !RefBankSelect; RefEpoch++;
        assert (ActiveBank == RefBankSelect && CoeffEpoch == RefEpoch) else $fatal(1,"coefficient version mismatch");
    endtask
    task automatic ClearHistory;
        Drain();
        @(negedge Clk); StateClearValid = 1;
        @(posedge Clk); assert (StateClearReady) else $fatal(1,"partial-prefix history clear not ready");
        @(negedge Clk); StateClearValid = 0;
        for (int Index = 0; Index < 80; Index++) RefHistory[Index] = 0;
    endtask
    task automatic Send(input int Samples, input bit Gaps, input bit MarkLast);
        for (int Index = 0; Index < Samples; Index++) begin
            @(negedge Clk); SValid = 1; SData = 16'($urandom); SLast = MarkLast && Index == Samples-1;
            do @(posedge Clk); while (!SReady);
            if (Gaps && $urandom_range(0,3) == 0) begin
                @(negedge Clk); SValid = 0;
                repeat ($urandom_range(1,4)) @(negedge Clk);
            end
        end
        @(negedge Clk); SValid = 0; SLast = 0;
    endtask
    initial begin
        repeat (4) @(negedge Clk); ResetN = 1;
        Send(4,0,1); Drain(); // 未提交任何系数时仍应产生确定的零。
        Coefficients(0); Commit(); ClearHistory();
        Send(1024,0,1); Drain();
        RandomStall = 1;
        for (int Run = 0; Run < 40; Run++) begin
            Send(Run%7+1,1,1); Drain();
        end
        Send(65,1,1); Drain(); Send(64,1,1); Drain();
        Send(1,0,0); Drain(); Send(2,0,0); Drain(); // 无last暂停，也排出部分组。
        for (int Run = 0; Run < 6; Run++) begin
            Coefficients(Run[0]); Commit();
            Send(61+Run,1,1); Drain();
        end
        for (int Shift = 0; Shift < 32; Shift++) begin
            @(negedge Clk); ShiftValid = 1; ShiftData = 5'(Shift); RefShift = Shift;
            @(posedge Clk); assert (ShiftReady) else $fatal(1,"shift after prefix not ready");
            @(negedge Clk); ShiftValid = 0;
            Send(31+Shift%3,1,1); Drain();
        end
        ClearHistory();
        // 旧输出留在FIFO期间完成新系数提交，FIFO必须保留旧epoch。
        RandomStall = 0; Coefficients(0); ForceStall = 1;
        Send(3,0,1); Commit();
        repeat (4) @(negedge Clk);
        ForceStall = 0; Drain(); Send(20,0,1); Drain();
        assert (OutputStallCycles > 0 && !ConfigError && !CommitPending) else $fatal(1,"status or stall observation failed");
        Send(1,0,1); Drain(); ClearHistory(); Send(100,1,1); Drain();
        // 热复位不清RAM数据，Written和CoeffInitialized必须阻止旧系数泄漏。
        ForceStall = 1; Send(4,0,1); repeat (20) @(negedge Clk);
        ResetN = 0; repeat (3) @(negedge Clk);
        for (int Bank = 0; Bank < 2; Bank++)
            for (int Index = 0; Index < 41; Index++) RefBank[Bank][Index] = 0;
        RefBankSelect = 0; RefEpoch = 0; RefShift = 15; ForceStall = 0; ResetN = 1;
        Send(1,0,1); Drain();
        Coefficients(1); Commit(); Send(64,1,1); Drain();
        $display("SCALAR_TRIPLE PASS checked=%0d accepted=%0d produced=%0d saturation=%0d tails/history/partial_coeff/epoch/counters/reset",Checked,Accepted,Produced,Saturated);
        $finish;
    end
    initial begin #1000000; $fatal(1,"scalar test timeout"); end
endmodule
`default_nettype wire
