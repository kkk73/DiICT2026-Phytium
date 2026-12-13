    // 保持原有配置/读回顺序，在真实搬运后检查统计地址仍读零。
    task automatic TestReservedStats;
        logic [31:0] Value, GlobalPayload, GlobalReads, GlobalWrites;
        logic [31:0] Src, Dst;
        begin
            Src = SramBase + 32'h9000;
            Dst = SramBase + 32'ha000;
            for (int Index = 0; Index < 64; Index++) begin
                MemPut(Src + Index, 8'(8'h31 + Index));
                MemPut(Dst + Index, 8'hcc);
            end
            CsrWriteOk(32'h8, 32'h2);
            DirectMemcpy(3, 64, Src, Dst);
            CsrReadOk(32'h28, GlobalPayload);
            CsrReadOk(32'h2c, GlobalReads);
            CsrReadOk(32'h30, GlobalWrites);
            if ({GlobalPayload, GlobalReads, GlobalWrites} != 0)
                Fail("application DMA statistics must read zero");
            for (int Channel = 0; Channel < Nch; Channel++) begin
                for (int Offset = 'h3c; Offset <= 'h4c; Offset += 4) begin
                    ChRead(Channel, 32'(Offset), Value);
                    if (Value != 0) Fail("removed channel statistics must read zero");
                end
            end
            $display("[PASS] APP_DMA_NO_COUNTERS global/channel statistics read zero after memory copy");
        end
    endtask

    // Exercise the complete software-visible channel read matrix through both
    // the first and last channel windows.  This is intentionally run before any
    // transfer so the optional performance-counter aperture is also checked in
    // its reset/zero state (including a counter-elided implementation).
    task automatic TestCsrMatrix;
        int                 Ch, J;
        int                 unsigned RwOff[0:7];
        int                 unsigned RoOff[0:12];
        logic        [31:0] ExpectedLocal, Actual, CfgValue;
        begin
            RwOff[0] = 32'h00; RwOff[1] = 32'h04; RwOff[2] = 32'h08;
            RwOff[3] = 32'h0c; RwOff[4] = 32'h10; RwOff[5] = 32'h14;
            RwOff[6] = 32'h18; RwOff[7] = 32'h1c;
            RoOff[0] = 32'h28; RoOff[1] = 32'h2c; RoOff[2] = 32'h30;
            RoOff[3] = 32'h34; RoOff[4] = 32'h38; RoOff[5] = 32'h3c;
            RoOff[6] = 32'h40; RoOff[7] = 32'h44; RoOff[8] = 32'h48;
            RoOff[9] = 32'h4c; RoOff[10] = 32'h50; RoOff[11] = 32'h54;
            RoOff[12] = 32'h58;
            CsrReadOk(32'h04, Actual);
            if (Actual !== 32'h0003_0000) Fail("DMA application interface version is not v3");
            for (Ch = 0; Ch < Nch; Ch++) begin
                for (J = 0; J < 8; J++) begin
                    ExpectedLocal = 32'ha500_0000 | (32'(Ch) << 16) | (32'(J) << 8) | J;
                    ChWrite(Ch, RwOff[J], ExpectedLocal);
                end
            end
            for (Ch = 0; Ch < Nch; Ch++) begin
                for (J = 0; J < 8; J++) begin
                    ExpectedLocal = 32'ha500_0000 | (32'(Ch) << 16) | (32'(J) << 8) | J;
                    ChRead(Ch, RwOff[J], Actual);
                    if (RwOff[J] == 32'h18) ExpectedLocal = 32'd1024;
                    if (RwOff[J] == 32'h1c) ExpectedLocal = 32'd0;
                    if (Actual !== ExpectedLocal)
                        Fail($sformatf("CSR channel %0d RW offset %h read=%h expected=%h",
                                                      Ch, RwOff[J], Actual, ExpectedLocal));
                end
                ChRead(Ch, 32'h24, Actual);
                CfgValue = 32'ha500_0000 | (32'(Ch) << 16) | (32'(3) << 8) | 3;
                ExpectedLocal = CfgValue & 32'h40;
                if (Actual !== ExpectedLocal)
                    Fail($sformatf("CSR channel %0d STATUS read=%h expected=%h",
                                                  Ch, Actual, ExpectedLocal));
                for (J = 0; J < 13; J++) begin
                    ChRead(Ch, RoOff[J], Actual);
                    case (RoOff[J])
                        32'h28: ExpectedLocal = 32'ha500_0000 | (32'(Ch) << 16);
                        32'h2c: ExpectedLocal = 32'ha500_0000 | (32'(Ch) << 16) | 32'h0000_0101;
                        32'h30: ExpectedLocal = 32'ha500_0000 | (32'(Ch) << 16) | 32'h0000_0202;
                        32'h34: ExpectedLocal = 32'ha500_0000 | (32'(Ch) << 16) | 32'h0000_0404;
                        default: ExpectedLocal = 0;
                    endcase
                    if (Actual !== ExpectedLocal)
                        Fail($sformatf("CSR channel %0d alias/RO offset %h read=%h expected=%h",
                                                      Ch, RoOff[J], Actual, ExpectedLocal));
                end
            end
            CsrReadOk(32'h28, Actual); if (Actual !== 0) Fail("global payload CSR not zero");
            CsrReadOk(32'h2c, Actual); if (Actual !== 0) Fail("global read-beat CSR not zero");
            CsrReadOk(32'h30, Actual); if (Actual !== 0) Fail("global write-beat CSR not zero");
            CsrReadOk(32'h34, Actual); if (Actual !== 0) Fail("global wait CSR not zero");
            // Restore reset defaults before the transfer-oriented tests below.
            for (Ch = 0; Ch < Nch; Ch++) begin
                for (J = 0; J < 8; J++) begin
                    ExpectedLocal = (RwOff[J] == 32'h18) ? 32'd1024 : 32'd0;
                    ChWrite(Ch, RwOff[J], ExpectedLocal);
                end
            end
            $display("[PASS] six-channel CSR RW/status/performance read matrix and aperture boundaries");
        end
    endtask

    task automatic TestTailLengths;
        int                 Lens[0:10]; int I, K; logic [31:0] Src, Dst;
        begin
            Lens[0]=1; Lens[1]=2; Lens[2]=3; Lens[3]=4; Lens[4]=31; Lens[5]=32;
            Lens[6]=33; Lens[7]=64; Lens[8]=65; Lens[9]=257; Lens[10]=4096;
            for (I=0; I<=10; I++) begin
                Src = SramBase + 32'h0100 + I*32'h0400;
                Dst = SramBase + 32'h1000 + I*32'h0400;
                for (K=0; K<Lens[I]; K++) begin MemPut(Src+K, 8'(int'(8'h40)+K+I)); MemPut(Dst+K, 8'hcc); end
                if (Lens[I] == 4096) begin
                    MemCopyCycles = 0; MemRBeats = 0; MemWBeats = 0;
                    MemRwOverlap = 0; MemAddrOverlap = 0;
                    MemCopyCapture = 1'b1;
                end
                DirectMemcpy(I % Nch, Lens[I], Src, Dst);
                if (Lens[I] == 4096) begin
                    MemCopyCapture = 1'b0;
                    if (MemRBeats != 1024 || MemWBeats != 1024)
                        Fail($sformatf("4096-byte MEM copy beats R=%0d W=%0d expected=1024/1024",
                                                      MemRBeats, MemWBeats));
                    if (MemRwOverlap == 0)
                        Fail("4096-byte MEM copy did not overlap R/W payload handshakes");
                    $display("[PERF] MEM_COPY_4096 cycles=%0d R=%0d W=%0d RW=%0d AR_AW=%0d",
                                      MemCopyCycles, MemRBeats, MemWBeats,
                                      MemRwOverlap, MemAddrOverlap);
                end
            end
            $display("[PASS] direct memory<->memory tail lengths 1/2/3/4/31/32/33/64/65/257/4096");
        end
    endtask

        task automatic TestMemoryPageSplit;
                logic [31:0] Src, Dst;
                int          Trial, K;
                localparam int Length = 259;
                begin
                        for (Trial = 0; Trial < 2; Trial++) begin
                                Src = SramBase + (Trial == 0 ? 32'h0f80 : 32'h0ffc);
                                Dst = SramBase + (Trial == 0 ? 32'h2ffc : 32'h2f80);
                                for (K = 0; K < Length; K++) begin
                                        MemPut(Src + K, 8'(K * 19 + Trial * 7 + 1));
                                        MemPut(Dst + K, 8'hd7);
                                end
                                MemPut(Dst - 1, 8'ha6);
                                MemPut(Dst + Length, 8'h69);
                                DirectMemcpy(2, Length, Src, Dst);
                                if (MemGet(Dst - 1) !== 8'ha6 || MemGet(Dst + Length) !== 8'h69)
                                        Fail("memory copy overwrote adjacent bytes at page split");
                        end
                        $display("[PASS] memory copy different source/destination page offsets and byte tail");
                end
        endtask

    task automatic TestChannelFairness;
        int                 Ch, K; logic [31:0] Src, Dst; int N;
        begin
            for (Ch=0; Ch<Nch; Ch++) begin
                Src=SramBase+32'h3000+Ch*32'h200; Dst=SramBase+32'h5000+Ch*32'h200; N=64+Ch;
                for(K=0;K<N;K++) begin MemPut(Src+K,8'(int'(8'ha0)+Ch+K)); MemPut(Dst+K,8'h00); end
                ClearChannel(Ch); ClearChannelPending(Ch);
                ChWrite(Ch,0,Src); ChWrite(Ch,4,Dst); ChWrite(Ch,8,N);
                ChWrite(Ch,12,Cfg(0,0,1,1,0,1,1)); ChWrite(Ch,32'h20,1);
            end
            for (Ch=0; Ch<Nch; Ch++) WaitDone(Ch,0);
            $display("[PASS] six-channel concurrent round-robin / no starvation");
        end
    endtask

    task automatic TestDescriptors;
        logic        [31:0] D0, D1, D2, Src0, Dst0, Src1, Dst1, St;
        logic        [31:0] Completed0Base, Completed1Base;
        int                 K, FetchBase;
        begin
            FetchBase = DescriptorFetches;
            D0=SramBase+32'h7000; D1=SramBase+32'h7040; D2=SramBase+32'h7080;
            Src0=SramBase+32'h7800;
            Dst0=SramBase+32'h7900; Src1=SramBase+32'h7a00; Dst1=SramBase+32'h7b00;
            for(K=0;K<16;K++) begin MemPut(Src0+K,8'(int'(8'h11)+K)); MemPut(Src1+K,8'(int'(8'h81)+K)); end
            WriteDesc(D1,Src1,Dst1,16,Cfg(0,0,1,1,0,1,1)|(1<<17),0,0,32'hb1,32'h444d4131);
            WriteDesc(D0,Src0,Dst0,16,Cfg(0,0,1,1,0,0,1)|(1<<16)|(1<<17),D1,0,32'ha0,32'h444d4131);
            WriteDesc(D2,Src1,Dst1,16,Cfg(0,0,1,1,0,1,1)|(1<<17),0,0,32'hb2,32'h444d4131);
            ClearChannel(1); ClearChannelPending(1);
            ChRead(1,32'h38,Completed1Base);
            ChWrite(1,32'h0c,Cfg(0,0,1,1,1,0,0));
            ChWrite(1,32'h10,D2); ChWrite(1,32'h18,8); ChWrite(1,32'h20,1);
            ClearChannel(0); ClearChannelPending(0);
            ChRead(0,32'h38,Completed0Base);
            ChWrite(0,32'h0c,Cfg(0,0,1,1,1,0,0));
            ChWrite(0,32'h10,D0); ChWrite(0,32'h18,8); ChWrite(0,32'h20,1);
            WaitDone(0,0); WaitDone(1,0);
            for(K=0;K<16;K++) begin if(MemGet(Dst0+K)!==MemGet(Src0+K)) Fail("descriptor d0 mismatch");
                if(MemGet(Dst1+K)!==MemGet(Src1+K)) Fail("independent descriptor d2 mismatch"); end
            ChRead(0,32'h38,St);
            if (St != Completed0Base + 2)
                Fail($sformatf("descriptor ch0 completed count=%0d base=%0d",
                                              St, Completed0Base));
            ChRead(1,32'h38,St);
            if (St != Completed1Base + 1)
                Fail($sformatf("descriptor ch1 completed count=%0d base=%0d",
                                              St, Completed1Base));
            ChRead(0,32'h54,St);
            if (St != 0) Fail($sformatf("removed LAST_TAG CSR nonzero=%h", St));
            ChRead(0,32'h10,St);
            if (St != D1) Fail($sformatf("DESC_HEAD live cursor=%h expected=%h", St, D1));
            begin : DescAliasCheck
                logic        [31:0] CurDesc;
                ChRead(0,32'h34,CurDesc);
                if (CurDesc != St) Fail("DESC_HEAD/CUR_DESC live alias mismatch");
            end
            if (DescriptorFetches != FetchBase + 3)
                Fail($sformatf("descriptor fetch count=%0d expected=3",
                                              DescriptorFetches - FetchBase));
            $display("[PASS] descriptor chain-tail and independent concurrent channel");
        end
    endtask

    // FIR descriptor state is intentionally continuous across a chain unless
    // the descriptor explicitly requests RESET_FIR_STATE.  The first chain
    // below has two 2-sample descriptors and no reset request; the second
    // descriptor requests one clear and checks its ordering against payload.

    task automatic TestCircularStop;
        logic        [31:0] D, Src, Dst, St, StatusDiag, RemainDiag;
        logic        [31:0] CompletedBase; int K;
        begin
            D=SramBase+32'h7c00; Src=SramBase+32'h7d00; Dst=SramBase+32'h7e00;
            for(K=0;K<32;K++) begin MemPut(Src+K,8'(int'(8'hd0)+K)); MemPut(Dst+K,8'h00); end
            WriteDesc(D,Src,Dst,32,Cfg(0,0,1,1,0,1,1)|(1<<15)|(1<<16)|(1<<17),D,0,32'hcc,32'h444d4131);
            ClearChannel(2); ClearChannelPending(2); ChWrite(2,32'h0c,Cfg(0,0,1,1,1,0,0));
            ChWrite(2,32'h10,D); ChWrite(2,32'h14,3); ChWrite(2,32'h18,16);
            ChRead(2,32'h38,CompletedBase);
            ChWrite(2,32'h20,1); WaitDone(2,0); ChRead(2,32'h38,St);
            if (St != CompletedBase + 3)
                Fail($sformatf("finite circular loop count=%0d base=%0d",
                                              St, CompletedBase));
            ChRead(2,32'h14,St);
            if (St != 1) Fail($sformatf("LOOP_COUNT live remaining=%0d expected=1", St));
            LoopCount = 3;
            CsrWriteOk(32'h10, 1<<2);
            ClearChannel(2); ClearChannelPending(2); ChWrite(2,32'h0c,Cfg(0,0,1,1,1,0,0));
            ChWrite(2,32'h10,D); ChWrite(2,32'h14,100); ChWrite(2,32'h18,128);
            ChRead(2,32'h38,CompletedBase); ChWrite(2,32'h20,1);
            for (K=0; K<Timeout; K++) begin
                ChRead(2,32'h38,St); if (St > CompletedBase) break;
            end
            if (K == Timeout) Fail("circular run did not complete a descriptor before STOP");
            #37; ChWrite(2,32'h20,4); StopCount++;
            for(K=0;K<Timeout;K++) begin
                ChRead(2,32'h24,St);
                if (^St === 1'bx) Fail("circular STOP STATUS contains X");
                if(St[3]) break;
            end
            if(K==Timeout) begin
                ChRead(2,32'h24,StatusDiag); ChRead(2,32'h30,RemainDiag);
                $display("[DIAG] circular STOP status=%h remain=%0d", StatusDiag, RemainDiag);
                Fail("circular graceful STOP timeout");
            end
            $display("[PASS] finite circular descriptor and graceful STOP");
        end
    endtask

    task automatic TestInvalidError;
        logic        [31:0] D, Src, Dst, St;
        begin
            D=SramBase+32'h7f00; Src=SramBase+32'h0100; Dst=SramBase+32'h0200;
            WriteDesc(D,Src,Dst,8,Cfg(0,0,1,1,0,1,1)|(1<<17),0,0,32'hbad,32'h0);
            // A fetch/validation error occurs before descriptor CONFIG is usable,
            // so the launch CONFIG owns IRQ_ERROR for this case.
            ClearChannel(3); ClearChannelPending(3); ChWrite(3,32'h0c,Cfg(0,0,1,1,1,0,1));
            ChWrite(3,32'h10,D); ChWrite(3,32'h18,4); ChWrite(3,32'h20,1);
            WaitDone(3,1); ChRead(3,32'h50,St); if(St != 4) Fail("bad magic wrong error code"); ErrorCount++;
            ClearChannel(4); ClearChannelPending(4);
            ChWrite(4,0,32'h5000_0000); ChWrite(4,4,SramBase+32'h2000);
            ChWrite(4,8,8); ChWrite(4,12,Cfg(0,0,1,1,0,1,1)); ChWrite(4,32'h20,1);
            WaitDone(4,1); ChRead(4,32'h50,St); if(St != 6) Fail("AXI source error code mismatch"); ErrorCount++;
            $display("[PASS] illegal descriptor and AXI DECERR exit");
        end
    endtask

    task automatic TestStreamEndpoints;
        logic [31:0] Src, Dst;
        int K, TxBase;
        begin
            Src=SramBase+32'h2200; Dst=SramBase+32'h2400;
            for (K=0; K<67; K++) QueueUartRx(8'(K*7+1));
            ClearChannel(0); ClearChannelPending(0);
            ChWrite(0,0,0); ChWrite(0,4,Dst); ChWrite(0,8,67);
            ChWrite(0,12,Cfg(2,0,0,1,0,1,1)); ChWrite(0,32'h20,1); WaitDone(0,0);
            for (K=0; K<67; K++) if (MemGet(Dst+K) !== 8'(K*7+1)) Fail("UART RX byte order");
            TxBase=UartTxCount;
            for (K=0; K<67; K++) MemPut(Src+K,8'(K*11+9));
            ClearChannel(3); ClearChannelPending(3);
            ChWrite(3,0,Src); ChWrite(3,4,0); ChWrite(3,8,67);
            ChWrite(3,12,Cfg(0,2,1,0,0,1,1)); ChWrite(3,32'h20,1); WaitDone(3,0);
            if (UartTxCount != TxBase+67) Fail("UART TX byte count");
            for (K=0; K<67; K++) if (UartTxSeen[TxBase+K] !== 8'(K*11+9)) Fail("UART TX byte order");
            $display("[PASS] memory/UART DMA both directions, 67-byte streams");
        end
    endtask

    task automatic TestPathIrq;
        logic        [31:0] St, Irqst;
        begin
            ClearChannel(2); ClearChannelPending(2);
            ChWrite(2,0,0); ChWrite(2,4,0); ChWrite(2,8,2);
            // UART->FIR was outside the required memory-mediated data paths.
            ChWrite(2,12,Cfg(2,1,0,0,0,1,1));
            CsrWriteOk(32'h1c, 1<<2);
            ChWrite(2,32'h20,1); WaitDone(2,1); ChRead(2,32'h50,St);
            if(St != 1) Fail("removed UART->FIR path was not rejected"); ErrorCount++;
            if (!Irq) Fail("enabled error IRQ absent");
            CsrReadOk(32'h20,Irqst);
            if ((Irqst & 32'hffff_c3fb) != 0 || !Irqst[10]) Fail("IRQ_STATUS error bitmap absent");
            CsrWriteOk(32'h14,1<<2); CsrReadOk(32'h14,Irqst);
            if(Irqst[2]) Fail("ERROR W1C failed");
            if (Irq) Fail("IRQ did not clear after ERROR W1C");
            $display("[PASS] removed non-memory endpoint path rejects with IRQ pending/W1C");
        end
    endtask

