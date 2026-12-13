`timescale 1ns/1ps
`default_nettype none
module TbFirBuffer;
    logic Clk = 0, ResetN = 0, Run = 0;
    logic [4:0] ChannelSegments [0:7];
    logic SValid = 0, SReady, MValid, MReady = 1, LoadValid;
    logic [2:0] SChannel = 0, LoadSegment;
    logic [5:0] LoadIndex;
    logic signed [15:0] SampleData = 0, LoadSamples [0:3], LoadCoefficients [0:3];
    logic CoeffValid = 0, CoeffReady;
    logic [2:0] CoeffChannel = 0, CoeffSegment = 0;
    logic [5:0] CoeffIndex = 0;
    logic signed [15:0] CoeffData = 0;
    logic StateClearValid = 0, StateClearReady, ClearStatus = 0, ConfigError, Busy;
    logic [2:0] StateClearChannel = 0;
    logic [7:0] ConfiguredChannels;
    logic signed [15:0] History [0:7][0:80], Coefficients [0:7][0:4][0:39];
    logic signed [15:0] Expected [0:4][0:39];
    logic [39:0] Loaded [0:4];
    logic [4:0] ExpectedMask;
    logic [31:0] RandomState = 32'h5a21_9e37;
    int Jobs = 0, Operands = 0, Writes = 0;
    bit Pending = 0;
    always #5 Clk = ~Clk;
    FirBuffer Dut (.*);

    function automatic int Length(input int Segment);
        return Segment < 2 ? 10 : Segment == 2 ? 20 : Segment == 3 ? 40 : 2;
    endfunction

    always @(posedge Clk) begin
        RandomState = {RandomState[30:0],RandomState[31]^RandomState[21]^RandomState[1]^RandomState[0]};
        if (!ResetN) begin
            Pending = 0;
            for (int Channel = 0; Channel < 8; Channel++)
                for (int Tap = 0; Tap < 81; Tap++) History[Channel][Tap] = 0;
        end else begin
            if (StateClearValid && StateClearReady)
                for (int Tap = 0; Tap < 81; Tap++) History[StateClearChannel][Tap] = 0;
            if (CoeffValid && CoeffReady && CoeffSegment < 5 &&
                !(CoeffChannel[2] && CoeffSegment >= 3) && int'(CoeffIndex) < Length(int'(CoeffSegment)))
                Coefficients[CoeffChannel][CoeffSegment][CoeffIndex] = CoeffData;
            if (SValid && SReady) begin
                int Offset;
                if (Pending) $fatal(1,"buffer overwrote unfinished task");
                Pending = 1; Offset = 0; Writes = 0;
                ExpectedMask = ChannelSegments[SChannel];
                for (int Segment = 0; Segment < 5; Segment++) begin
                    Loaded[Segment] = 0;
                    if (ExpectedMask[Segment]) begin
                        for (int Tap = 0; Tap < Length(Segment); Tap++)
                            Expected[Segment][Tap] = Offset+Tap == 0 ? SampleData : History[SChannel][Offset+Tap-1];
                        Offset += Length(Segment);
                    end
                end
                for (int Tap = 80; Tap > 0; Tap--) History[SChannel][Tap] = History[SChannel][Tap-1];
                History[SChannel][0] = SampleData;
            end
            if (LoadValid) begin
                if (!Pending || !ExpectedMask[LoadSegment]) $fatal(1,"unexpected buffer read");
                for (int Lane = 0; Lane < 4; Lane++) begin
                    int Tap;
                    Tap = int'(LoadIndex)+Lane;
                    if (Tap < Length(int'(LoadSegment))) begin
                        if (Loaded[LoadSegment][Tap] || LoadSamples[Lane] !== Expected[LoadSegment][Tap] ||
                            LoadCoefficients[Lane] !== Coefficients[SChannel][LoadSegment][Tap])
                            $fatal(1,"buffer operand ch=%0d segment=%0d tap=%0d got=%0d expected=%0d",
                                   SChannel,LoadSegment,Tap,LoadSamples[Lane],Expected[LoadSegment][Tap]);
                        Loaded[LoadSegment][Tap] = 1;
                        Operands++;
                    end
                end
            end
            if (Pending && (|Dut.WriteEn)) begin
                if ($countones(Dut.WriteEn) != 1 || CoeffValid) $fatal(1,"buffer write collision");
                Writes++;
            end
            if (MValid && MReady) begin
                if (!Pending || Writes != 1) $fatal(1,"sample must be written exactly once");
                for (int Segment = 0; Segment < 5; Segment++)
                    if (ExpectedMask[Segment])
                        for (int Tap = 0; Tap < Length(Segment); Tap++)
                            if (!Loaded[Segment][Tap]) $fatal(1,"incomplete operand window");
                Pending = 0; Jobs++;
            end
        end
    end

    task automatic Load;
        for (int Channel = 0; Channel < 8; Channel++)
            for (int Segment = 0; Segment < (Channel < 4 ? 5 : 3); Segment++)
                for (int Tap = 0; Tap < Length(Segment); Tap++) begin
                    @(negedge Clk); CoeffValid = 1; CoeffChannel = 3'(Channel);
                    CoeffSegment = 3'(Segment); CoeffIndex = 6'(Tap); CoeffData = 16'(RandomState);
                    @(posedge Clk); if (!CoeffReady) $fatal(1,"buffer coefficient blocked");
                end
        @(negedge Clk); CoeffValid = 0;
    endtask
    task automatic Clear(input int Channel);
        if (Channel < 0 || Channel > 7) $fatal(1,"clear channel out of range");
        @(negedge Clk); StateClearValid = 1; StateClearChannel = 3'(Channel);
        @(posedge Clk); if (!StateClearReady) $fatal(1,"buffer clear blocked");
        @(negedge Clk); StateClearValid = 0;
    endtask
    task automatic Send(input int Channel, input bit Stall);
        if (Channel < 0 || Channel > 7) $fatal(1,"sample channel out of range");
        @(negedge Clk); SValid = 1; SChannel = 3'(Channel);
        SampleData = Jobs % 3 == 0 ? 16'sh8000 : 16'(RandomState);
        do @(posedge Clk); while (!SReady);
        @(negedge Clk); SValid = 0; MReady = !Stall;
        while (!MValid) @(negedge Clk);
        if (Stall) begin
            Run = 0; CoeffValid = 1; StateClearValid = 1;
            repeat (7) begin
                @(negedge Clk);
                if (!MValid || SReady || CoeffReady || StateClearReady) $fatal(1,"buffer held task/configuration changed");
            end
            CoeffValid = 0; StateClearValid = 0; MReady = 1; Run = 1;
        end
        @(negedge Clk);
    endtask
    initial begin
        for (int Channel = 0; Channel < 8; Channel++) ChannelSegments[Channel] = Channel < 4 ? 31 : 7;
        repeat (4) @(negedge Clk); ResetN = 1;
        Run = 1; SValid = 1;
        repeat (3) begin @(negedge Clk); if (SReady) $fatal(1,"buffer used old/unwritten coefficients"); end
        Run = 0; SValid = 0;
        CoeffValid = 1; CoeffChannel = 4; CoeffSegment = 3;
        @(negedge Clk); CoeffValid = 0;
        if (!ConfigError) $fatal(1,"buffer accepted invalid coefficient");
        ClearStatus = 1; @(negedge Clk); ClearStatus = 0;
        Load(); if (ConfiguredChannels != 8'hff) $fatal(1,"buffer configuration incomplete");
        Run = 1;
        // More than two full wraps of every long/short channel, with independent random data.
        for (int Job = 0; Job < 2304; Job++) Send(Job%8,Job%67 == 0);
        // Cover every supported coarse combination; changed layouts clear only their channel.
        for (int Mask = 1; Mask < 32; Mask++) begin
            Run = 0; Clear(0); ChannelSegments[0] = 5'(Mask); Run = 1;
            repeat (3) Send(0,0);
        end
        for (int Mask = 1; Mask < 8; Mask++) begin
            Run = 0; Clear(7); ChannelSegments[7] = 5'(Mask); Run = 1;
            repeat (3) Send(7,0);
        end
        // Updating coefficients preserves samples; clearing samples preserves coefficients.
        Run = 0; Load(); Run = 1;
        for (int Channel = 0; Channel < 8; Channel++) Send(Channel,0);
        Run = 0; Clear(2); Run = 1; Send(2,0); Send(3,0);
        Run = 0; ResetN = 0;
        repeat (3) @(negedge Clk); ResetN = 1;
        if (ConfiguredChannels != 0) $fatal(1,"buffer reset leaked old coefficients");
        Load(); Run = 1;
        for (int Channel = 0; Channel < 8; Channel++) Send(Channel,0);
        if (Pending || Busy) $fatal(1,"buffer lost final task");
        $display("PASS FIR_BUFFER jobs=%0d operands=%0d all masks, ring wraps, one write, clear, update, stalls and reset",Jobs,Operands);
        $finish;
    end
    initial begin repeat (120000) @(posedge Clk); $fatal(1,"buffer timeout"); end
endmodule
`default_nettype wire
