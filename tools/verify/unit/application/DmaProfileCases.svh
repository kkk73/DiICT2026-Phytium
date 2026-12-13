    task automatic TestRemovedPaths;
        logic [31:0] Src, Dst, Desc, Value, Config;
        int Trial, K, ReadsBefore, WritesBefore;
        begin
            Src=SramBase+32'h5000; Dst=SramBase+32'h5200; Desc=SramBase+32'h5300;
            for (K=0; K<16; K++) begin MemPut(Src+K,8'(K+1)); MemPut(Dst+K,8'hd7); end
            for (Trial=0; Trial<5; Trial++) begin
                Config=Cfg(0,0,1,1,0,1,1);
                case (Trial)
                    0: Config=Cfg(1,0,0,1,0,1,1);
                    1: Config=Cfg(0,1,1,0,0,1,1);
                    2: Config=Config | (1<<9);
                    3: Config=Config | (1<<10);
                    4: Config=Config | (1<<18);
                    default: begin end
                endcase
                ClearChannel(5); ClearChannelPending(5);
                ChWrite(5,0,Trial==0 ? 0 : Src); ChWrite(5,4,Trial==1 ? 0 : Dst);
                ChWrite(5,8,16); ChWrite(5,12,Config);
                ReadsBefore=AxiReadBursts; WritesBefore=AxiWriteBursts;
                ChWrite(5,32'h20,1); WaitDone(5,1); ChRead(5,32'h50,Value);
                if (Value != 1 || ReadsBefore != AxiReadBursts || WritesBefore != AxiWriteBursts)
                    Fail("removed FIR direct configuration caused AXI traffic or wrong error");
                for (K=0; K<16; K++) if (MemGet(Dst+K) !== 8'hd7) Fail("rejected command changed destination");
            end
            // A valid descriptor fetch may occur; its removed endpoint or
            // control bit must be rejected before any payload access.
            for (Trial=0; Trial<3; Trial++) begin
                Config=Cfg(0,0,1,1,0,1,1)|(1<<17);
                if (Trial==0) Config=Cfg(0,1,1,0,0,1,1)|(1<<17);
                if (Trial==1) Config=Config|(1<<9);
                if (Trial==2) Config=Config|(1<<18);
                WriteDesc(Desc,Src,Trial==0 ? 0 : Dst,16,Config,0,0,0,32'h444d4131);
                ClearChannel(5); ClearChannelPending(5);
                ChWrite(5,12,Cfg(0,0,1,1,1,0,1)); ChWrite(5,32'h10,Desc);
                ReadsBefore=AxiReadBursts; WritesBefore=AxiWriteBursts;
                ChWrite(5,32'h20,1); WaitDone(5,1); ChRead(5,32'h50,Value);
                if (Value != 1 || AxiReadBursts != ReadsBefore+1 || AxiWriteBursts != WritesBefore)
                    Fail("removed descriptor mode caused payload traffic");
                for (K=0; K<16; K++) if (MemGet(Dst+K) !== 8'hd7) Fail("rejected descriptor changed memory");
            end
            ClearChannel(5); ClearChannelPending(5);
            ChWrite(5,12,Cfg(0,0,1,1,1,0,1)); ChWrite(5,32'h10,32'h60000000);
            ReadsBefore=AxiReadBursts;
            ChWrite(5,32'h20,1); WaitDone(5,1);
            if (AxiReadBursts != ReadsBefore) Fail("removed DDR descriptor address fetched");
            for (K=32'h38; K<=32'h88; K+=4) begin
                CsrWriteOk(32'(K),32'hffffffff); CsrReadOk(32'(K),Value);
                if (Value != 0) Fail("removed FIR performance CSR not zero");
            end
            $display("[PASS] APP_DMA_REJECT direct/descriptor FIR endpoints, clear/pipe bits and DDR descriptor, no payload side effects");
        end
    endtask

    task automatic TestUartDescriptors;
        logic [31:0] D0,D1,Src0,Src1,CountBefore,Value;
        int K,TxBase;
        begin
            D0=SramBase+32'h8000; D1=D0+32;
            Src0=SramBase+32'h8100; Src1=Src0+64; TxBase=UartTxCount;
            for (K=0; K<31; K++) MemPut(Src0+K,8'(K*3+5));
            for (K=0; K<17; K++) MemPut(Src1+K,8'(K*7+9));
            WriteDesc(D0,Src0,0,31,Cfg(0,2,1,0,0,0,1)|(1<<16)|(1<<17),D1,0,0,32'h444d4131);
            WriteDesc(D1,Src1,0,17,Cfg(0,2,1,0,0,1,1)|(1<<17),0,0,0,32'h444d4131);
            ClearChannel(1); ClearChannelPending(1); ChRead(1,32'h38,CountBefore);
            ChWrite(1,12,Cfg(0,2,1,0,1,0,1)); ChWrite(1,32'h10,D0); ChWrite(1,32'h20,1);
            WaitDone(1,0); ChRead(1,32'h38,Value);
            if (Value != CountBefore+2 || UartTxCount != TxBase+48) Fail("UART descriptor context/count mismatch");
            for (K=0; K<31; K++) if (UartTxSeen[TxBase+K] !== 8'(K*3+5)) Fail("UART first descriptor data");
            for (K=0; K<17; K++) if (UartTxSeen[TxBase+31+K] !== 8'(K*7+9)) Fail("UART second descriptor data");
            $display("[PASS] UART descriptor chaining preserves context across byte scheduling");
        end
    endtask

    task automatic TestMemoryFaults;
        logic [31:0] Src,Dst,Value;
        int K,Trial;
        begin
            Src=SramBase+32'h5400; Dst=SramBase+32'h5600;
            for (Trial=0; Trial<2; Trial++) begin
                for (K=0; K<259; K++) begin MemPut(Src+K,8'(K*13+3)); MemPut(Dst+K,8'hcc); end
                ClearChannel(4); ClearChannelPending(4);
                ChWrite(4,0,Src); ChWrite(4,4,Dst); ChWrite(4,8,259); ChWrite(4,12,Cfg(0,0,1,1,0,1,1));
                if (Trial==0) InjectReadError=1; else InjectWriteError=1;
                ChWrite(4,32'h20,1); WaitDone(4,1); ChRead(4,32'h50,Value);
                if (Value != (Trial==0 ? 6 : 7)) Fail("memory AXI error classification");
                for (K=0; K<259; K++) if (MemGet(Dst+K) !== 8'hcc) Fail("failed first burst changed destination");
                repeat (20) @(posedge ACLK);
                if (RdActive || WrActive || RValidQ || BValidQ) Fail("memory error did not drain AXI");
                DirectMemcpy(4,259,Src,Dst);
            end
            $display("[PASS] memory read/write error drain and subsequent copy recovery");
        end
    endtask

    task automatic TestOfferedAddressFault;
        logic [31:0] Src,Dst,Value;
        int K,Trial;
        begin
            Src=SramBase+32'h5800; Dst=SramBase+32'h5c00;
            for (Trial=0; Trial<2; Trial++) begin
                for (K=0; K<259; K++) begin MemPut(Src+K,8'(K*23+7)); MemPut(Dst+K,8'hac); end
                ClearChannel(4); ClearChannelPending(4);
                ChWrite(4,0,Src); ChWrite(4,4,Dst); ChWrite(4,8,259); ChWrite(4,12,Cfg(0,0,1,1,0,1,1));
                HoldWriteAddress=Trial==1;
                InjectWriteError=Trial==0;
                fork
                    begin
                        // After the first read address is accepted, either
                        // hold the next AR or fail that next read burst.
                        do @(posedge ACLK); while (!(MArValid && MArReady));
                        @(negedge ACLK);
                        if (Trial==0) HoldReadAddress=1;
                        else InjectReadError=1;
                        if (Trial==0) begin
                            do @(posedge ACLK); while (!(MBValid && MBReady && MBResp!=Okay));
                        end else begin
                            do @(posedge ACLK); while (!(MRValid && MRReady && MRLast && MRResp!=Okay));
                        end
                        repeat (4) begin
                            @(negedge ACLK);
                            if (Trial==0 && !MArValid) Fail("offered AR withdrawn after opposite error");
                            if (Trial==1 && !MAwValid) Fail("offered AW withdrawn after opposite error");
                        end
                        CsrReadOk(32'h14,Value);
                        if (Value[4]) Fail("DMA reported error before opposite address/response drained");
                        @(negedge ACLK); HoldReadAddress=0; HoldWriteAddress=0;
                    end
                    begin
                        ChWrite(4,32'h20,1); WaitDone(4,1);
                    end
                join
                ChRead(4,32'h50,Value);
                if (Value != (Trial==0 ? 7 : 6)) Fail("opposite-direction fault code changed");
                for (K=0; K<259; K++) begin
                    if (Trial==1 && K<64) begin
                        if (MemGet(Dst+K) !== MemGet(Src+K)) Fail("accepted good write prefix corrupted");
                    end else if (MemGet(Dst+K) !== 8'hac) Fail("fault wrote an unaccepted block");
                end
                DirectMemcpy(4,259,Src,Dst);
            end
            $display("[PASS] offered AR/AW retained through opposite-direction errors, response drain and recovery");
        end
    endtask

