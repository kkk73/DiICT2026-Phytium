`timescale 1ns/1ps
`default_nettype none

module TbAxiAsyncBridge;
    logic SClk = 0, MClk = 0;
    logic SResetN = 0, MResetN = 0;
    integer SHalf = 7, MHalf = 5;
    logic GenerateTraffic = 0, Drain = 0, Continuous = 0;
    integer AwStart, WStart, ArStart;
    integer ResetRound = 0;
    AxiTypes::RequestT SRequest, MRequest;
    AxiTypes::ResponseT SResponse, MResponse;
    logic AwFire, WFire, ArFire, BFire, RFire;
    logic [44:0] AwExpected [$], ArExpected [$];
    logic [32:0] WExpected [$];
    logic [1:0] BExpected [$];
    logic [34:0] RExpected [$];
    integer AwChecked = 0, WChecked = 0, ArChecked = 0, BChecked = 0, RChecked = 0;
    logic [44:0] AwValue, ArValue;
    logic [32:0] WValue;
    logic [1:0] BValue;
    logic [34:0] RValue;

    always #(SHalf) SClk = ~SClk;
    initial begin
        #1;
        forever #(MHalf) MClk = ~MClk;
    end

    AxiAsyncBridge Dut (.*);

    // 五个通道独立产生数据，故意让地址、数据、响应的空拍与背压不同。
    always @(negedge SClk) begin
        if (!SResetN) begin
            SRequest = '0;
        end else begin
            if (!SRequest.AwValid || AwFire) begin
                SRequest.AwValid = GenerateTraffic && ((Continuous || $urandom_range(0, 4) != 0));
                {SRequest.AwAddr, SRequest.AwSize, SRequest.AwBurst, SRequest.AwLen} =
                    {$urandom, 13'($urandom)};
            end
            if (!SRequest.WValid || WFire) begin
                SRequest.WValid = GenerateTraffic && ((Continuous || $urandom_range(0, 3) != 0));
                {SRequest.WData, SRequest.WLast} = {$urandom, 1'($urandom)};
            end
            if (!SRequest.ArValid || ArFire) begin
                SRequest.ArValid = GenerateTraffic && ((Continuous || $urandom_range(0, 5) != 0));
                {SRequest.ArAddr, SRequest.ArSize, SRequest.ArBurst, SRequest.ArLen} =
                    {$urandom, 13'($urandom)};
            end
            SRequest.BReady = Drain || (GenerateTraffic && (Continuous || $urandom_range(0, 1) != 0));
            SRequest.RReady = Drain || (GenerateTraffic && (Continuous || $urandom_range(0, 2) != 0));
        end
    end

    always @(negedge MClk) begin
        if (!MResetN) begin
            MResponse = '0;
        end else begin
            MResponse.AwReady = Drain || (GenerateTraffic && (Continuous || $urandom_range(0, 2) != 0));
            MResponse.WReady  = Drain || (GenerateTraffic && (Continuous || $urandom_range(0, 3) != 0));
            MResponse.ArReady = Drain || (GenerateTraffic && (Continuous || $urandom_range(0, 1) != 0));
            if (!MResponse.BValid || BFire) begin
                MResponse.BValid = GenerateTraffic && ((Continuous || $urandom_range(0, 3) != 0));
                MResponse.BResp = 2'($urandom);
            end
            if (!MResponse.RValid || RFire) begin
                MResponse.RValid = GenerateTraffic && ((Continuous || $urandom_range(0, 4) != 0));
                {MResponse.RData, MResponse.RResp, MResponse.RLast} =
                    {$urandom, 3'($urandom)};
            end
        end
    end

    always @(posedge SClk) begin
        AwFire = SRequest.AwValid && SResponse.AwReady;
        WFire  = SRequest.WValid  && SResponse.WReady;
        ArFire = SRequest.ArValid && SResponse.ArReady;
        if (SResetN) begin
            if (AwFire) AwExpected.push_back({SRequest.AwAddr, SRequest.AwSize, SRequest.AwBurst, SRequest.AwLen});
            if (WFire) WExpected.push_back({SRequest.WData, SRequest.WLast});
            if (ArFire) ArExpected.push_back({SRequest.ArAddr, SRequest.ArSize, SRequest.ArBurst, SRequest.ArLen});
            if (SResponse.BValid && SRequest.BReady) begin
                assert (BExpected.size() != 0) else $fatal(1, "Unexpected B response");
                BValue = BExpected.pop_front();
                assert (SResponse.BResp == BValue) else $fatal(1, "B response mismatch");
                BChecked++;
            end
            if (SResponse.RValid && SRequest.RReady) begin
                assert (RExpected.size() != 0) else $fatal(1, "Unexpected R response");
                RValue = RExpected.pop_front();
                assert ({SResponse.RData, SResponse.RResp, SResponse.RLast} == RValue)
                    else $fatal(1, "R response mismatch");
                RChecked++;
            end
        end
    end

    always @(posedge MClk) begin
        BFire = MResponse.BValid && MRequest.BReady;
        RFire = MResponse.RValid && MRequest.RReady;
        if (MResetN) begin
            if (BFire) BExpected.push_back(MResponse.BResp);
            if (RFire) RExpected.push_back({MResponse.RData, MResponse.RResp, MResponse.RLast});
            if (MRequest.AwValid && MResponse.AwReady) begin
                assert (AwExpected.size() != 0) else $fatal(1, "Unexpected AW");
                AwValue = AwExpected.pop_front();
                assert ({MRequest.AwAddr, MRequest.AwSize, MRequest.AwBurst, MRequest.AwLen} == AwValue)
                    else $fatal(1, "AW mismatch");
                AwChecked++;
            end
            if (MRequest.WValid && MResponse.WReady) begin
                assert (WExpected.size() != 0) else $fatal(1, "Unexpected W");
                WValue = WExpected.pop_front();
                assert ({MRequest.WData, MRequest.WLast} == WValue) else $fatal(1, "W mismatch");
                WChecked++;
            end
            if (MRequest.ArValid && MResponse.ArReady) begin
                assert (ArExpected.size() != 0) else $fatal(1, "Unexpected AR");
                ArValue = ArExpected.pop_front();
                assert ({MRequest.ArAddr, MRequest.ArSize, MRequest.ArBurst, MRequest.ArLen} == ArValue)
                    else $fatal(1, "AR mismatch");
                ArChecked++;
            end
        end
    end

    // 消费端被阻塞时，FIFO 不能换掉当前数据或撤回 VALID。
    assert property (@(posedge MClk) disable iff (!MResetN)
        MRequest.WValid && !MResponse.WReady |=> MRequest.WValid && $stable({MRequest.WData, MRequest.WLast}));
    assert property (@(posedge MClk) disable iff (!MResetN)
        MRequest.AwValid && !MResponse.AwReady |=> MRequest.AwValid &&
        $stable({MRequest.AwAddr, MRequest.AwSize, MRequest.AwBurst, MRequest.AwLen}));
    assert property (@(posedge MClk) disable iff (!MResetN)
        MRequest.ArValid && !MResponse.ArReady |=> MRequest.ArValid &&
        $stable({MRequest.ArAddr, MRequest.ArSize, MRequest.ArBurst, MRequest.ArLen}));
    assert property (@(posedge SClk) disable iff (!SResetN)
        SResponse.BValid && !SRequest.BReady |=> SResponse.BValid && $stable(SResponse.BResp));
    assert property (@(posedge SClk) disable iff (!SResetN)
        SResponse.RValid && !SRequest.RReady |=> SResponse.RValid &&
        $stable({SResponse.RData, SResponse.RResp, SResponse.RLast}));

    task automatic ResetBoth;
        GenerateTraffic = 0;
        Drain = 0;
        SResetN = 0;
        MResetN = 0;
        AwExpected.delete(); WExpected.delete(); ArExpected.delete();
        BExpected.delete(); RExpected.delete();
        repeat (16) @(negedge SClk);
        ResetRound++;
        // 两种释放顺序都让先启动的一侧先发送，检查另一侧还在复位时的排队。
        if (ResetRound[0]) begin
            SResetN = 1;
            GenerateTraffic = 1;
            repeat (7) @(negedge MClk);
            MResetN = 1;
        end else begin
            MResetN = 1;
            GenerateTraffic = 1;
            repeat (7) @(negedge SClk);
            SResetN = 1;
        end
        repeat (4) @(negedge MClk);
    endtask

    initial begin
        SRequest = '0;
        MResponse = '0;
        ResetBoth();
        repeat (1500) @(negedge SClk);
        // 队列非空时全局复位，随后换频率、分别释放并重新传输。
        SHalf = 3; MHalf = 11;
        ResetBoth();
        repeat (1500) @(negedge SClk);
        SHalf = 11; MHalf = 3;
        ResetBoth();
        repeat (1500) @(negedge SClk);
        SHalf = 3; MHalf = 5;
        Continuous = 1;
        ResetBoth();
        repeat (40) @(negedge MClk);
        AwStart = AwChecked; WStart = WChecked; ArStart = ArChecked;
        repeat (96) @(negedge MClk);
        assert (AwChecked - AwStart == 96 && WChecked - WStart == 96 && ArChecked - ArStart == 96)
            else $fatal(1, "CDC output inserted bubbles with continuous traffic");
        $display("CDC_STEADY PASS forward_beats=96 destination_cycles=96");
        GenerateTraffic = 0;
        Drain = 1;
        repeat (150) @(negedge SClk);
        assert (AwExpected.size() + WExpected.size() + ArExpected.size() + BExpected.size() + RExpected.size() == 0)
            else $fatal(1, "FIFO did not drain");
        assert (AwChecked > 500 && WChecked > 500 && ArChecked > 500 && BChecked > 500 && RChecked > 500)
            else $fatal(1, "Insufficient traffic");
        $display("CDC PASS aw=%0d w=%0d ar=%0d b=%0d r=%0d ratios=4 reset_during_traffic=3", AwChecked, WChecked, ArChecked, BChecked, RChecked);
        $finish;
    end
endmodule

`default_nettype wire
