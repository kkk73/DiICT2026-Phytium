# DiICT2026 · Eight-channel FIR acquisition SoC

[中文](README.md) · [Technical report in Chinese, 73 pages](DiICT2026_FIR_ASIC_Report_v2.pdf) · [Control protocol](tools/application/ControlProtocol.md) · [Apache-2.0](LICENSE)

Built for the Phytium challenge at DiICT 2026, this SoC samples eight 16-bit channels simultaneously at **200 ksample/s per channel**. Each channel has its own filter length and coefficients. A single Ethernet link carries control commands, filtered samples and diagnostic logs.

| Artix-7 board and AD7606 | Waveform viewer and filter controls |
|:---:|:---:|
| [![FPGA board wired to the parallel ADC](assets/Board.jpg)](assets/Board.jpg) | [![Eight-channel waveform viewer](assets/Scope.png)](assets/Scope.png) |

## Architecture

[![Acquisition, segmented FIR and Ethernet control paths](assets/Architecture.png)](assets/Architecture.png)

Four channels support up to 82 taps and four support up to 40. The scheduler assigns 10-, 10-, 20-, 40- and 2-tap segments to different parts of the same convolution window. The hardware sums the partial results before rounding and saturation. Each channel retains its own history and Q1.15 coefficients. Samples flow directly from the ADC through the filter to Ethernet, bypassing the CPU and memory DMA.

At 200 ksample/s, switching a linear-phase filter from 82 to 20 taps reduces group delay from 202.5 μs to 47.5 μs. The hardware has 360 cycles at 72 MHz to process each frame. With all channels at maximum length and no backpressure, RTL simulation measured a maximum of **261 cycles (3.625 μs)**, leaving 99 cycles before the next frame.

## Quick start

Install Python 3.11+, GNU Make, g++ and Verilator. These tests run without the Arm CPU RTL.

```bash
make check
python3 -B tools/Application.py test --case ApplicationStream
make test
```

The integration test drives a parallel ADC model, compares filtered samples against reference values and checks Ethernet CRC, IPv4 checksum and UDP payloads. Look for `PASS APPLICATION_STREAM` and `PACKET_CHECK PASS`.

| Command | Coverage |
| --- | --- |
| `make check` | Project structure, naming and source manifests |
| `make test` | 30 unit tests, 5 CPU-free integration tests and 33 host tests |
| `make application-firmware` | Build and check 13 ARMv6-M firmware images |
| `make ci` | Full suite including 24 Cortex-M0 system tests running bare-metal C |

## FPGA prototype

Use the `arm-none-eabi-` toolchain for firmware. Full-system simulation and FPGA builds require separately licensed [Cortex-M0 RTL](THIRD_PARTY_NOTICES.md). The prototype targets the XC7A100T (`xc7a100tfgg484-2L`) with Vivado 2023.2.

```bash
make application-firmware
make check-m0
make ci
make application-bit
```

[Load the bitstream](tools/fpga/application/README.md) from `workspace/application/fpga/timing/Application.bit` and [write the SD image](software/application/boot/README.md) from `workspace/application/firmware/ControlSd.img`. The board starts with acquisition stopped. Its default address is `192.168.0.4`. Use a host address such as `192.168.0.100/24`.

```bash
python3 tools/application/ControlClient.py --command '*IDN?' --command 'ACQ:START'
python3 tools/application/ReceiveSamples.py --frames 1000 --output Samples.csv
python3 tools/application/ControlClient.py --command 'ACQ:STOP'
```

Run these commands sequentially so only one process binds UDP port 8080. The repository includes [Python clients](tools/application/README.md) and [coefficient examples](tools/application/demo/coefficients/README.md). The Windows GUI shown above is a separate application.

## FPGA results

| XC7A100T after routing | Acquisition · `main` | Performance · [dual-82](https://github.com/kkk73/DiICT2026-Phytium/tree/dual-82) |
| --- | ---: | ---: |
| Cortex-M0 clock | 72 MHz | 72 MHz |
| FIR clock | 72 MHz | 112.5 MHz |
| LUTs | 15,651 | 24,118 |
| Flip-flops | 9,552 | 13,821 |
| BRAM tiles | 10.5 | 13.5 |
| DSP48E1 slices | 117 | 126 |

The performance design measures the FIR core and DMA independently. With continuous three-sample blocks, the symmetric FIR core delivers **3 samples/cycle** after pipeline fill. In a separate 128-bit BRAM copy test, DMA read and wrote 4,096 bytes each. At 112.5 MHz, the union of read and write data activity covered 286 cycles, giving **8,192 × 112.5 / 286 = 3,222.38 MB/s** of aggregate active bandwidth. See section 5.3 and table 25 of the report.

The `dual-82` tag contains both designs. To inspect it in a separate directory, run:

```bash
git worktree add --detach ../DiICT-dual dual-82
```

## 90 nm physical implementation

Chapter 6 describes DC synthesis and ICC2 place and route for an **81-tap acquisition snapshot**. Consolidating the history and coefficient storage from 17 banks to 4 reduced FIR SRAM macro area by **65.41%**, from 0.657752 to 0.227499 mm². Total post-route cell area was 2.026213 mm². The current FPGA design supports up to 82 taps.

## Source and licensing

[Hardware](src/application/README.md) · [FIR scheduler](src/application/fir/Scheduler.md) · [Firmware](software/application/README.md) · [Test manifest](tools/ApplicationSources.json)

Chapter 9 describes the competition submission. This repository includes project RTL, verification, firmware and build scripts. Arm CPU sources, foundry libraries and the physical implementation package are external. Run `make clean-preview` before `make clean` to review generated files under `workspace/`.

Original project code is licensed under the [Apache License 2.0](LICENSE). See [licensing and third-party notices](THIRD_PARTY_NOTICES.md) for the report, figures and external dependencies.
