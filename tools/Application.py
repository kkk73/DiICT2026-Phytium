#!/usr/bin/env python3
"""Build application RTL, FIR units and firmware with isolated outputs."""
import argparse
import hashlib
import importlib.util
import json
import re
import sys
from pathlib import Path

Root = Path(__file__).resolve().parents[1]
# Use the existing compiler/test runner, with a separate manifest and workspace.
Spec = importlib.util.spec_from_file_location('DiictBuildBackend', Root / 'tools/Performance.py')
Backend = importlib.util.module_from_spec(Spec)
sys.dont_write_bytecode = True
Spec.loader.exec_module(Backend)
Backend.Workspace = Root / 'workspace/application'
Backend.Manifest = Root / 'tools/ApplicationSources.json'


def Check():
    Data = json.loads(Backend.Manifest.read_text())
    for Name, Files in Data.items():
        if not isinstance(Files, list):
            continue
        for Relative in Files:
            if 'src/performance/' in Relative or Path(Relative).name in {'DmaFirPipeline.sv', 'DmaPipeMonitor.sv'} or Path(Relative).name in {'DmaPerfCounter.sv', 'StreamMonitor.sv'} or 'Ddr' in Path(Relative).name:
                raise ValueError(f'Unexpected design dependency in {Name}: {Relative}')
    Backend.Check()
    for Case in Data['Tests'].values():
        for Relative in Case.get('includes', []):
            File = Root / Relative
            if not File.is_file() or not File.resolve().is_relative_to(Root / 'tools/verify'):
                raise ValueError('Invalid test include: ' + Relative)
    print('APPLICATION SOURCE CHECK PASS: separate design, no DDR; App-only SD SPI')


def NoCounters():
    Files = [File for File in Backend.Sources('Cpu') if Path(File).name != 'CpuMonitor.sv']
    Backend.Run(['verilator', '--lint-only', '-Wall', '--language', '1800-2012',
                 *['--Wno-' + Warning for Warning in Backend.CpuWarnings],
                 '-GEnableDebugMonitor=0',
                 '-I' + str(Root / 'src/core/m0_designstart/core/cortexm0ds'),
                 '--top-module', 'CpuSystem', *Files], 'Lint-StatusMonitorOff', ShowOutput=False)


def Report():
    Data = json.loads(Backend.Manifest.read_text())
    Results = []
    Inputs = {Path(File) for Files in Data.values() if isinstance(Files, list) for File in Files}
    for Name, Case in Data['Tests'].items():
        Text = (Backend.Workspace / 'logs' / ('Test-' + Name + '.log')).read_text()
        if not any(Marker in Text for Marker in Case['pass_markers']):
            raise ValueError('Missing PASS evidence: ' + Name)
        Results.append({'name': Name, 'level': Case['level'], 'result': 'PASS'})
        Inputs.add(Path(Case['source']))
        Inputs.update(Path(File) for File in Case.get('includes', []))
    Inputs.update(File.relative_to(Root) for File in (Root / 'software/application').rglob('*')
                  if File.is_file() and File.suffix in {'.c', '.h', '.S', '.ld'})
    Inputs.update(File.relative_to(Root) for Directory in ('tools/application', 'tools/verify/host/application', 'tools/fpga/application')
                  for File in (Root / Directory).rglob('*') if File.suffix in {'.py', '.tcl', '.xdc', '.json'})
    Inputs.update(map(Path, ('tools/Application.py', 'tools/Application.mk', 'tools/ApplicationSources.json', 'software/application/Makefile')))
    Hashes = {File.as_posix(): hashlib.sha256((Root / File).read_bytes()).hexdigest()
              for File in sorted(Inputs)}
    for Top in [*Data['Lint'], 'CpuSystem']:
        if not (Backend.Workspace / 'logs' / ('Lint-' + Top + '.log')).is_file():
            raise ValueError('Missing lint evidence: ' + Top)
    FirmwareLog = (Backend.Workspace / 'logs/Firmware.log').read_text()
    if FirmwareLog.count('CM0 image OK:') != 13:
        raise ValueError('Expected thirteen checked firmware images')
    if 'APP_FIRMWARE_ISA PASS images=13' not in FirmwareLog:
        raise ValueError('Missing Thumb-only firmware instruction check')
    HostLog = (Backend.Workspace / 'logs/Host-Packets.log').read_text()
    if not re.search(r'Ran 11 tests\b', HostLog) or '\nOK\n' not in HostLog:
        raise ValueError('Missing packet checker host tests')
    SdHostLog = (Backend.Workspace / 'logs/Host-Sd.log').read_text()
    if not re.search(r'Ran 12 tests\b', SdHostLog) or '\nOK\n' not in SdHostLog:
        raise ValueError('Missing SD image host tests')
    ControlHostLog = (Backend.Workspace / 'logs/Host-Control.log').read_text()
    if not re.search(r'Ran 10 tests\b', ControlHostLog) or '\nOK\n' not in ControlHostLog:
        raise ValueError('Missing network control host tests')
    PacketMetrics = {}
    for Name in ('UdpTransmitter', 'ApplicationStream', 'CpuApplication', 'CpuAcquisition', 'UdpConsole', 'CpuBoot', 'CpuBootConsole', 'CpuSdBoot', 'CpuSdSlot', 'CpuConsole', 'CpuSdConsole'):
        Text = (Backend.Workspace / 'logs' / ('Packets-' + Name + '.log')).read_text()
        Match = re.search(r'PACKET_CHECK PASS packets=(\d+)', Text)
        if not Match or int(Match[1]) == 0:
            raise ValueError('Missing independent packet check: ' + Name)
        PacketMetrics[Name] = int(Match[1])
    HasFir = 'FirManual' in Data['Tests']
    FirMetrics = {}
    if HasFir:
        for Name, ExpectedTaps, Samples, Latency in (
                ('FirUnit', {1, 2, 10, 20, 40}, 128, 8),
                ('FirManual', {2, 10, 20, 40, 60, 70, 80, 82}, 160, 12)):
            Text = (Backend.Workspace / 'logs' / ('Test-' + Name + '.log')).read_text()
            Pattern = r'^PERF_FIR_' + ('UNIT' if Name == 'FirUnit' else 'MANUAL') + \
                      r' taps=(\d+) samples=(\d+) cycles=(\d+) latency=(\d+)$'
            Rows = [dict(zip(('taps', 'samples', 'cycles', 'latency_cycles'), map(int, Row)))
                    for Row in re.findall(Pattern, Text, re.MULTILINE)]
            if len(Rows) != len(ExpectedTaps) or {Row['taps'] for Row in Rows} != ExpectedTaps or any(
                    Row['samples'] != Samples or Row['cycles'] != Samples or
                    Row['latency_cycles'] != Latency for Row in Rows):
                raise ValueError('FIR throughput/latency records disagree: ' + Name)
            FirMetrics[Name] = Rows
    HasScheduler = 'FirScheduler' in Data['Tests']
    SchedulerMetrics = {}
    DmaLog = (Backend.Workspace / 'logs/Test-Dma.log').read_text()
    for Marker in ('APP_DMA_REJECT', 'UART descriptor chaining preserves context',
                   'memory read/write error drain and subsequent copy recovery',
                   'offered AR/AW retained through opposite-direction errors',
                   'APP_DMA_NO_COUNTERS'):
        if Marker not in DmaLog:
            raise ValueError('Missing application DMA evidence: ' + Marker)
    DmaMatch = re.findall(r'^\[PERF\] MEM_COPY_4096 cycles=(\d+) R=(\d+) W=(\d+) RW=(\d+) AR_AW=(\d+)$',
                          DmaLog, re.MULTILINE)
    if len(DmaMatch) != 1 or tuple(map(int, DmaMatch[0])) != (2762, 1024, 1024, 394, 17):
        raise ValueError('Application memory-copy performance changed')
    if HasScheduler:
        PoolLog = (Backend.Workspace / 'logs/Test-FirPool.log').read_text()
        BufferLog = (Backend.Workspace / 'logs/Test-FirBuffer.log').read_text()
        SegmentLog = (Backend.Workspace / 'logs/Test-FirSegment.log').read_text()
        MathLog = (Backend.Workspace / 'logs/Test-FirMath.log').read_text()
        ScheduleLog = (Backend.Workspace / 'logs/Test-FirScheduler.log').read_text()
        if 'inactive and idle arithmetic holds' not in MathLog:
            raise ValueError('Missing inactive-task arithmetic hold evidence')
        PoolRows = re.findall(r'^PERF_FIR_POOL samples=256 cycles=(\d+) max_latency=(\d+)$', PoolLog, re.MULTILINE)
        if len(PoolRows) != 1 or int(PoolRows[0][0]) > 256*41 or int(PoolRows[0][1]) != 40:
            raise ValueError('Missing pool prefetch budget record')
        if 'PASS FIR_BUFFER' not in BufferLog or 'one write, clear, update, stalls and reset' not in BufferLog:
            raise ValueError('Missing shared synchronous buffer evidence')
        for Taps in (1, 2, 10, 20, 40):
            Latency = 1 + (Taps-1).bit_length()
            if f'PASS FIR_SEGMENT taps={Taps} samples=256 latency={Latency}' not in SegmentLog:
                raise ValueError('Missing unchanged segment arithmetic evidence')
        Match = re.findall(r'^PERF_FIR_SCHEDULER frames=(\d+) samples=(\d+) issue_cycles=(\d+) '
                           r'first_frame_cycles=(\d+) sample_latency_max=(\d+)$', ScheduleLog, re.MULTILINE)
        if len(Match) != 1:
            raise ValueError('Missing scheduler record')
        Frames, Samples, IssueCycles, FirstCycles, SampleLimit = map(int, Match[0])
        if (Frames, Samples, SampleLimit) != (2, 16, 40) or FirstCycles >= 360:
            raise ValueError('Scheduler prefetch budget exceeded')
        Deadline = re.findall(r'^PERF_FIR_DEADLINE frames=(\d+) interval_cycles=(\d+) max_frame_cycles=(\d+)$',
                              ScheduleLog, re.MULTILINE)
        if len(Deadline) != 1:
            raise ValueError('Missing sampling interval record')
        Groups, Interval, MaxCycles = map(int, Deadline[0])
        if Groups != 4096 or Interval != 360 or MaxCycles >= Interval:
            raise ValueError('Scheduler missed 8x200 ksample/s requirement')
        SchedulerMetrics = {'channels': 8, 'long_channels': 4, 'long_max_taps': 82,
                            'short_channels': 4, 'short_max_taps': 40,
                            'continuous_issue_samples': Samples, 'continuous_issue_cycles': IssueCycles,
                            'sample_latency_limit_cycles': SampleLimit, 'first_group_latency_cycles': FirstCycles,
                            'deadline_test_groups': Groups, 'deadline_interval_cycles': Interval,
                            'max_group_cycles': MaxCycles, 'retained_sample_bytes': 960, 'coefficient_bytes': 976,
                            'allocated_storage_bits': 24576, 'memory_banks': 4,
                            'work_window_data_bits': 2624,
                            'storage': 'shared synchronous input buffer and coefficient region, four 1RW+1R banks',
                            'sample_writes_per_task': 1,
                            'segment_pipeline_cycles': {'2': 2, '10': 5, '20': 6, '40': 7},
                            'segment_results_held_until_join': True,
                            'buffer_addressing': 'fixed bank wiring and four-word pointers',
                            'idle_arithmetic_hold_verified': True,
                            'inactive_arithmetic_hold_verified': True, 'power_measured': False}
    StreamLog = (Backend.Workspace / 'logs/Test-ApplicationStream.log').read_text()
    Rate = re.findall(r'^PERF_APP_RATE groups=(\d+) triggers=(\d+) interval_cycles=360 clock_hz=72000000 max_fir_cycles=(\d+)$', StreamLog, re.MULTILINE)
    if len(Rate) != 1 or int(Rate[0][0]) < 2048 or int(Rate[0][2]) >= 360:
        raise ValueError('Missing sustained ADC/FIR/network sampling evidence')
    SchedulerMetrics['adc_stream_rate'] = dict(zip(('groups', 'triggers', 'max_fir_cycles'), map(int, Rate[0])))
    Stage = 'application_fir_small'
    Result = {'stage': Stage, 'rtl_tests': Results,
              'firmware_images_checked': 13, 'adc_implemented': True,
              'fir_units_implemented': HasFir, 'fir_manual_composition_verified': HasFir,
              'fir_soc_integrated': True, 'fir_scheduler_implemented': HasScheduler,
              'eight_channel_fir_implemented': HasScheduler, 'fir_metrics': FirMetrics,
              'scheduler_metrics': SchedulerMetrics,
              'dma_profile': 'memory_uart', 'dma_version': '0x00030000',
              'dma_fir_endpoint': False, 'dma_fir_pipeline': False,
              'dma_channels': 6, 'dma_chain_loop_stop': True,
              'hardware_performance_counters': False, 'cpu_status_monitor': True,
              'dma_memory_metrics': {'bytes': 4096, 'cycles': 2762,
                                     'read_beats': 1024, 'write_beats': 1024,
                                     'read_write_handshake_overlap_cycles': 394},
              'bootloader': {'application_base': 4096, 'application_max_bytes': 12288,
                             'crc32_verified': True, 'invalid_image_rejected': True,
                             'exception_forwarding_verified': True, 'network_update': False, 'sd_boot': True, 'sd_max_programs': 4,
                             'sd_spi_hz': {'initial': 200000, 'data': 4000000},
                             'sd_read_only': True, 'sd_board_tested': False,
                             'sd_system_tests': [Row['name'] for Row in Results if Row['name'].startswith('CpuSd')]},
              'network_console': {'mmio_base': '0x40020100', 'magic': 'LOG1',
                                  'text_bytes_per_packet': 16, 'receive_implemented': True,
                                  'control_port': 8081, 'request_max_bytes': 192,
                                  'request_replay_verified': True, 'startup_acquiring': False},
              'udp_implemented': True, 'udp_profile': 'ipv4_static_or_broadcast_udp_control_and_data',
              'packet_checks': PacketMetrics, 'packet_checker_host_tests': 11, 'sd_image_host_tests': 12, 'control_host_tests': 10,
              'clock_hz': {'soc_configured': 72000000, 'network_configured': 125000000},
              'adc_period_soc_cycles': 360, 'adc_target_sample_hz_per_channel': 200000,
              'result_fifo_groups': 16, 'udp_payload_bytes': 28,
              'phy_receive_implemented': True, 'udp_command_receive': True, 'arp_implemented': False,
              'ddr_included': False, 'spi_included': True, 'new_bitstream': False,
              'new_board_measurement': False, 'source_sha256': Hashes}
    Destination = Backend.Workspace / 'verification/Acquisition.json'
    Destination.parent.mkdir(parents=True, exist_ok=True)
    Destination.write_text(json.dumps(Result, indent=2) + '\n')
    print(f'APPLICATION REPORT PASS: {len(Results)} RTL tests; {Destination}')


def Main():
    Parser = argparse.ArgumentParser(description=__doc__)
    Parser.add_argument('action', choices=('check', 'lint', 'test', 'firmware', 'report', 'fir', 'host'))
    Parser.add_argument('--case')
    Parser.add_argument('--level', choices=('unit', 'integration', 'system'))
    Parser.add_argument('--cross-compile', default='arm-none-eabi-')
    Arguments = Parser.parse_args()
    try:
        if Arguments.action == 'check':
            Check()
        elif Arguments.action == 'report':
            Report()
        elif Arguments.action == 'host':
            Backend.Run([sys.executable, str(Root / 'tools/verify/host/application/TestPackets.py')], 'Host-Packets')
            Backend.Run([sys.executable, str(Root / 'tools/verify/host/application/TestSd.py')], 'Host-Sd')
            Backend.Run([sys.executable, str(Root / 'tools/verify/host/application/TestControl.py')], 'Host-Control')
        elif Arguments.action == 'fir':
            for Name in ('FirMath', 'FirUnit', 'FirSum', 'FirQuantize', 'FirManual', 'FirBuffer', 'FirSegment', 'FirPool', 'FirScheduler'):
                Backend.Run(['verilator', '--lint-only', '-Wall', '--language', '1800-2012',
                             '--top-module', Name, *Backend.Sources(Name)],
                            'Lint-' + Name, ShowOutput=False)
                Backend.Test(Name)
        elif Arguments.action == 'lint':
            Backend.Lint(CheckCpuCdc=False)
            NoCounters()
        elif Arguments.action == 'firmware':
            Backend.Run(['make', '--no-print-directory', '-C', str(Root / 'software/application'),
                         'CROSS_COMPILE=' + Arguments.cross_compile, 'all'], 'Firmware')
        else:
            Data = json.loads(Backend.Manifest.read_text())
            if Arguments.case:
                Cases = [Arguments.case]
            elif Arguments.level:
                Cases = [Name for Name, Case in Data['Tests'].items() if Case['level'] == Arguments.level]
            else:
                Parser.error('test requires --case or --level')
            for Name in Cases:
                Backend.Test(Name)
                if Name in {'UdpTransmitter', 'ApplicationStream', 'CpuApplication', 'CpuAcquisition', 'CpuBoot', 'CpuBootConsole', 'CpuSdBoot', 'CpuSdSlot', 'UdpConsole', 'CpuConsole', 'CpuSdConsole'}:
                    Command = [sys.executable, str(Root / 'tools/verify/host/application/CheckPackets.py'),
                               str(Backend.Workspace / 'logs' / (Name + 'Packets.txt'))]
                    if Name in {'CpuBoot','CpuBootConsole','CpuSdBoot','CpuSdSlot','UdpConsole','CpuConsole','CpuSdConsole'}:
                        Command += ['--allow-console']
                    if Name == 'UdpConsole': Command += ['--expect-console','2']
                    if Name == 'ApplicationStream':
                        Command += ['--golden', str(Backend.Workspace / 'logs/ApplicationGolden.csv'),
                                    '--destination-ip', '192.168.0.99', '--destination-mac', '02:22:33:44:55:66']
                    elif Name.startswith('Cpu') and Name not in {'CpuConsole', 'CpuSdConsole'}:
                        Command += ['--golden', str(Backend.Workspace / 'logs' / (Name + 'Golden.csv'))]
                    Backend.Run(Command, 'Packets-' + Name)
    except (OSError, ValueError, KeyError, RuntimeError) as Error:
        print(f'APPLICATION ERROR: {Error}', file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(Main())
