`timescale 1ns/1ps
`default_nettype none
module TbAppProgramMemory;
    logic ACLK = 0, ARESETn = 0;
    always #5 ACLK = !ACLK;
    logic SAwValid = 0, SAwReady, SWValid = 0, SWReady, SWLast = 0;
    logic SBValid, SBReady = 0, SArValid = 0, SArReady, SRValid, SRReady = 0, SRLast;
    logic [31:0] SAwAddr = 0, SWData = 0, SArAddr = 0, SRData;
    logic [2:0] SAwSize = 2, SArSize = 2;
    logic [1:0] SAwBurst = 1, SArBurst = 1, SBResp, SRResp;
    logic [7:0] SAwLen = 0, SArLen = 0;
    AppProgramMemory Dut (.*);

    // 每次写先送地址，再插入空拍；B响应保持期间检查其值不变。
    task automatic Write(input logic [31:0] Addr, Data, input logic [2:0] Size,
                         input logic [7:0] Length, input logic [1:0] Burst, Response);
        @(negedge ACLK);
        SAwAddr = Addr; SAwSize = Size; SAwLen = Length; SAwBurst = Burst; SAwValid = 1;
        do @(posedge ACLK); while (!SAwReady);
        @(negedge ACLK); SAwValid = 0;
        repeat (2) @(negedge ACLK);
        for (int Beat = 0; Beat <= int'(Length); Beat++) begin
            SWValid = 1; SWData = Data + 32'(Beat); SWLast = Beat == int'(Length);
            do @(posedge ACLK); while (!SWReady);
            @(negedge ACLK); SWValid = 0;
            repeat (Beat % 3) @(negedge ACLK);
        end
        wait (SBValid);
        repeat (5) begin
            @(negedge ACLK);
            if (!SBValid || SBResp != Response) $fatal(1,"write response/address %h got %b", Addr, SBResp);
        end
        SBReady = 1; @(negedge ACLK); SBReady = 0;
    endtask

    task automatic Read(input logic [31:0] Addr, Data, input logic [2:0] Size,
                        input logic [7:0] Length, input logic [1:0] Burst, Response);
        @(negedge ACLK);
        SArAddr = Addr; SArSize = Size; SArLen = Length; SArBurst = Burst; SArValid = 1;
        do @(posedge ACLK); while (!SArReady);
        @(negedge ACLK); SArValid = 0;
        for (int Beat = 0; Beat <= int'(Length); Beat++) begin
            wait (SRValid);
            repeat (3) begin
                @(negedge ACLK);
                if (!SRValid || SRResp != Response || SRLast != (Beat == int'(Length)) ||
                    SRData != (Response != 0 ? 0 : Data + (Burst == 1 ? 32'(Beat) : 0)))
                    $fatal(1,"read addr=%h beat=%0d data=%h resp=%b",Addr,Beat,SRData,SRResp);
            end
            SRReady = 1; @(negedge ACLK); SRReady = 0;
        end
    endtask

    initial begin
        repeat (4) @(negedge ACLK); ARESETn = 1;
        Write('h1000, 'h11223344, 2, 3, 1, 0);
        Read ('h1000, 'h11223344, 2, 3, 1, 0);
        Write('h1001, 'haa, 0, 0, 1, 0);
        Write('h1002, 'hbbcc, 1, 0, 1, 0);
        Read ('h1000, 'hbbccaa44, 2, 0, 1, 0);
        Read ('h1001, 'haa, 0, 0, 1, 0);
        Read ('h1002, 'hbbcc, 1, 0, 1, 0);
        Write('h1100, 'h12340000, 2, 3, 0, 0);
        Read ('h1100, 'h12340003, 2, 3, 0, 0);
        Write('h0ffc, 'hffffffff, 2, 0, 1, 2);
        Read ('h0ffc, 0, 2, 0, 1, 0);
        Write('h1ffc, 'hffffffff, 2, 1, 1, 2);
        Read ('h1ffc, 0, 2, 0, 1, 0);
        Write('h3ffc, 'h5555aaaa, 2, 0, 1, 0);
        Read ('h3ffc, 'h5555aaaa, 2, 0, 1, 0);
        Write('h4000, 1, 2, 0, 1, 3);
        Read ('h4000, 0, 2, 2, 1, 3);
        Write('h1001, 1, 2, 0, 1, 2);
        Write('h1200, 1, 2, 0, 2, 2);
        Read ('h1200, 0, 2, 0, 1, 0);
        @(negedge ACLK); ARESETn = 0;
        repeat (4) @(negedge ACLK); ARESETn = 1;
        Read ('h1000, 'hbbccaa44, 2, 0, 1, 0);
        $display("PASS APP_PROGRAM_MEMORY protected boot, byte/half/word, INCR/FIXED, backpressure, errors, reset retention");
        $finish;
    end
    initial begin #100000; $fatal(1,"program memory timeout"); end
endmodule
`default_nettype wire
