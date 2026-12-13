    task automatic WriteReg(input logic [15:0] Offset, input logic [31:0] Data,
                            input logic [1:0] Response = 0);
        @(negedge Clk);
        SAwAddr = 32'h40020000 + {16'd0, Offset};
        SAwLen = 0; SAwSize = 2; SAwBurst = 1; SAwValid = 1;
        // 提前给出 W，检查从端不依赖 AW/W 同拍。
        SWValid = 1; SWData = Data; SWLast = 1;
        do @(posedge Clk); while (!SAwReady);
        @(negedge Clk); SAwValid = 0;
        do @(posedge Clk); while (!SWReady);
        @(negedge Clk); SWValid = 0;
        wait (SBValid);
        repeat (3) @(negedge Clk);
        if (!SBValid || SBResp !== Response) $fatal(1, "AXI write %h response=%b expected=%b", Offset, SBResp, Response);
        SBReady = 1;
        @(negedge Clk); SBReady = 0;
    endtask

    task automatic ReadReg(input logic [15:0] Offset, output logic [31:0] Data,
                           input logic [1:0] Response = 0);
        logic [31:0] Held;
        @(negedge Clk);
        SArAddr = 32'h40020000 + {16'd0, Offset};
        SArLen = 0; SArSize = 2; SArBurst = 1; SArValid = 1;
        do @(posedge Clk); while (!SArReady);
        @(negedge Clk); SArValid = 0;
        wait (SRValid);
        Held = SRData;
        repeat (3) begin
            @(negedge Clk);
            if (!SRValid || SRData !== Held || SRResp !== Response || !SRLast)
                $fatal(1, "AXI read payload changed or bad response at %h", Offset);
        end
        Data = SRData;
        SRReady = 1;
        @(negedge Clk); SRReady = 0;
    endtask

    task automatic WaitIdle;
        logic [31:0] Status;
        for (int Cycle = 0; Cycle < 10000; Cycle++) begin
            ReadReg(16'h000c, Status);
            if (!Status[1]) return;
        end
        $fatal(1, "Application did not drain status=%h", Status);
    endtask
